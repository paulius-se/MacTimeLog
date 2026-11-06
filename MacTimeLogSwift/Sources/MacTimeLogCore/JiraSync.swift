import Foundation

/// Command line for the external `gtimelog2jira` script, which reads the MacTimeLog log
/// (configured via `timelog = …` in its gtimelogrc) and creates Jira work logs.
///
///     env/bin/python gtimelog2jira.py -c ./gtimelogrc --since 2026-10-01 --until 2026-11-01
public struct JiraSyncCommand: Equatable, Sendable {
    public let executable: URL
    public let arguments: [String]
    public let workingDirectory: URL

    public enum SetupError: LocalizedError, Equatable {
        case pythonNotFound(String)
        case scriptNotFound(String)
        case configNotFound(String)
        case emptyRange

        public var errorDescription: String? {
            switch self {
            case .pythonNotFound(let path): "Python interpreter not found or not executable: \(path)"
            case .scriptNotFound(let path): "gtimelog2jira script not found: \(path)"
            case .configNotFound(let path): "gtimelog2jira config file not found: \(path)"
            case .emptyRange: "The “to” date must not be earlier than the “from” date."
            }
        }
    }

    /// - Parameters:
    ///   - since: first day to sync (`--since`, inclusive).
    ///   - until: day after the last day to sync (`--until`, exclusive — the script compares
    ///     entry end times with midnight of that day).
    public static func make(python: String, script: String, config: String,
                            since: Date, until: Date, dryRun: Bool, verbose: Bool,
                            calendar: Calendar = .current,
                            fileManager: FileManager = .default) throws -> JiraSyncCommand {
        let pythonPath = expand(python)
        let scriptPath = expand(script)
        guard fileManager.isExecutableFile(atPath: pythonPath) else { throw SetupError.pythonNotFound(pythonPath) }
        guard fileManager.fileExists(atPath: scriptPath) else { throw SetupError.scriptNotFound(scriptPath) }

        let workingDirectory = URL(fileURLWithPath: scriptPath).deletingLastPathComponent()
        var configPath = expand(config)
        if !configPath.hasPrefix("/") {
            configPath = workingDirectory.appendingPathComponent(configPath).standardizedFileURL.path
        }
        guard fileManager.fileExists(atPath: configPath) else { throw SetupError.configNotFound(configPath) }

        let sinceDay = calendar.startOfDay(for: since)
        let untilDay = calendar.startOfDay(for: until)
        guard sinceDay < untilDay else { throw SetupError.emptyRange }

        var arguments = [scriptPath, "-c", configPath,
                         "--since", dayString(sinceDay, calendar: calendar),
                         "--until", dayString(untilDay, calendar: calendar)]
        if dryRun { arguments.append("--dry-run") }
        if verbose { arguments.append("-v") }

        return JiraSyncCommand(executable: URL(fileURLWithPath: pythonPath),
                               arguments: arguments,
                               workingDirectory: workingDirectory)
    }

    /// Shell-style rendering, for display and copy/paste into Terminal.
    public var commandLine: String {
        ([executable.path] + arguments).map(Self.shellQuoted).joined(separator: " ")
    }

    static func expand(_ path: String) -> String {
        (path.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
    }

    static func dayString(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func shellQuoted(_ s: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:@~+,"))
        if !s.isEmpty, s.unicodeScalars.allSatisfy(safe.contains) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Interprets gtimelog2jira's output. The script exits with status 0 even on
/// configuration errors, so the text is what tells success from failure.
public struct JiraSyncSummary: Equatable, Sendable {
    public var added = 0
    public var errors = 0
    public var hasPartialOverlapWarning = false
    /// Set when the script reported a configuration problem or crashed.
    public var failure: String?

    public static let passwordPrompt = "Enter Jira password"

    public init(output: String, exitStatus: Int32) {
        for line in output.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("ADD:") { added += 1 }
            else if line.hasPrefix("ERR:") { errors += 1 }
            else if line.hasPrefix("WARNING!") { hasPartialOverlapWarning = true }
            else if failure == nil, line.hasPrefix("Error:") {
                failure = line.dropFirst("Error:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        if failure == nil, output.contains("Traceback (most recent call last)") {
            failure = "The script crashed. See the output for details."
        } else if failure == nil, exitStatus != 0 {
            failure = "The script exited with status \(exitStatus)."
        }
    }

    public var succeeded: Bool { failure == nil && errors == 0 }
}

/// Runs a process with stdout+stderr merged and streamed line-by-line-ish to the main
/// queue, and allows writing to its stdin (used to answer the password prompt).
public final class StreamingProcess: @unchecked Sendable {
    /// Called on the main queue with decoded output chunks, in order.
    public var onOutput: ((String) -> Void)?
    /// Called on the main queue once, after all output was delivered.
    public var onExit: ((Int32) -> Void)?

    private let process = Process()
    private let outputPipe = Pipe()
    private let inputPipe = Pipe()
    private var pendingBytes = Data()

    public init(executable: URL, arguments: [String], workingDirectory: URL?, extraEnvironment: [String: String] = [:]) {
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONUNBUFFERED"] = "1"
        environment["PYTHONIOENCODING"] = "utf-8"
        environment.merge(extraEnvironment) { $1 }
        process.environment = environment
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        process.standardInput = inputPipe
    }

    public func start() throws {
        // The handler runs on one serial background queue, so chunks keep their order.
        outputPipe.fileHandleForReading.readabilityHandler = { [self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                let tail = String(decoding: pendingBytes, as: UTF8.self)
                pendingBytes.removeAll()
                process.waitUntilExit()
                let status = process.terminationStatus
                DispatchQueue.main.async {
                    if !tail.isEmpty { self.onOutput?(tail) }
                    self.onExit?(status)
                }
                return
            }
            pendingBytes.append(data)
            let text = decodeCompleteUTF8()
            if !text.isEmpty {
                DispatchQueue.main.async { self.onOutput?(text) }
            }
        }
        try process.run()
    }

    public func write(_ text: String) {
        try? inputPipe.fileHandleForWriting.write(contentsOf: Data(text.utf8))
    }

    public func terminate() {
        if process.isRunning { process.terminate() }
    }

    public var isRunning: Bool { process.isRunning }

    /// Decodes the buffered bytes, keeping an incomplete trailing UTF-8 sequence for later.
    private func decodeCompleteUTF8() -> String {
        for keep in 0...min(3, pendingBytes.count) {
            let end = pendingBytes.count - keep
            if let s = String(data: pendingBytes.prefix(end), encoding: .utf8) {
                pendingBytes = Data(pendingBytes.suffix(keep))
                return s
            }
        }
        let s = String(decoding: pendingBytes, as: UTF8.self)
        pendingBytes.removeAll()
        return s
    }
}
