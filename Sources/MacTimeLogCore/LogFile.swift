import Foundation

/// Reads and writes the plain-text log used by the original MacTimeLog:
///
///     11-06-2026 08:07   __start__
///     11-06-2026 14:47   ACME :: ACME-7121 Reconciliation job
///     11-06-2026 15:10   lunch **
///
/// The format is kept byte-compatible so the old and new app can share one file.
public enum LogFormat {
    public static let projectSeparator = "::"
    static let dateLength = 16

    public static func makeDateFormatter(timeZone: TimeZone = .current) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM-dd-yyyy HH:mm"
        formatter.isLenient = false
        return formatter
    }

    /// Parses log text. Comment lines (`#`), blank lines and unparseable lines are skipped
    /// (the original app crashed on the latter). File order is preserved.
    public static func parse(_ text: String, formatter: DateFormatter) -> [LogEntry] {
        var result: [LogEntry] = []
        text.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.count >= dateLength, !line.hasPrefix("#") else { return }
            let datePart = String(line.prefix(dateLength))
            guard let date = formatter.date(from: datePart) else { return }

            let rest = line.dropFirst(dateLength).trimmingCharacters(in: .whitespaces)
            if let range = rest.range(of: projectSeparator) {
                let project = rest[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let task = rest[range.upperBound...].trimmingCharacters(in: .whitespaces)
                result.append(LogEntry(date: date, task: task, project: project))
            } else {
                result.append(LogEntry(date: date, task: rest, project: ""))
            }
        }
        return result
    }

    public static func line(for entry: LogEntry, formatter: DateFormatter) -> String {
        let date = formatter.string(from: entry.date)
        if entry.project.isEmpty {
            return "\(date)   \(entry.task)"
        }
        return "\(date)   \(entry.project) \(projectSeparator) \(entry.task)"
    }
}

public final class LogFile {
    public let url: URL
    private let formatter: DateFormatter

    public init(url: URL, timeZone: TimeZone = .current) throws {
        self.url = url
        self.formatter = LogFormat.makeDateFormatter(timeZone: timeZone)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: Data())
        }
    }

    public func read() throws -> [LogEntry] {
        let data = try Data(contentsOf: url)
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return LogFormat.parse(text, formatter: formatter)
    }

    /// Appends one entry. Makes sure it starts on a new line even if the file was
    /// hand-edited and the last line lacks a trailing newline.
    public func append(_ entry: LogEntry) throws {
        var line = LogFormat.line(for: entry, formatter: formatter) + "\n"
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        if size > 0 {
            try handle.seek(toOffset: size - 1)
            if let last = try handle.read(upToCount: 1), last != Data([0x0A]) {
                line = "\n" + line
            }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: Data(line.utf8))
    }

    public var modificationDate: Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Date with seconds dropped — the precision stored in the log.
    public static func truncatedToMinute(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .minute, for: date)?.start ?? date
    }
}

public enum AppPaths {
    /// `~/Library/Application Support/MacTimeLog` — the same folder the original app used.
    /// Override with the `MACTIMELOG_DATA_DIR` environment variable (handy for testing).
    public static var dataDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["MACTIMELOG_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MacTimeLog", isDirectory: true)
    }

    public static var logFile: URL { dataDirectory.appendingPathComponent("log.txt") }
    public static var legacyPreferencesFile: URL { dataDirectory.appendingPathComponent("user_prefs.ini") }
    public static var projectsFile: URL { dataDirectory.appendingPathComponent("projects.json") }
}
