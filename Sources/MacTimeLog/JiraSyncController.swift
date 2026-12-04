import AppKit
import Observation
import MacTimeLogCore

/// Runs the external gtimelog2jira script and collects its output.
@MainActor
@Observable
final class JiraSyncController {
    var period: ReportPeriod = .previousMonth
    var customFrom = Date()
    var customTo = Date()

    private(set) var output = ""
    private(set) var isRunning = false
    private(set) var runningDryRun = true
    private(set) var commandLine: String?
    private(set) var summary: JiraSyncSummary?
    private(set) var lastRunWasDryRun = true
    private(set) var setupError: String?

    /// True while the script waits for the Jira password (it isn't in the Keychain yet).
    var isAskingForPassword = false
    var passwordInput = ""

    @ObservationIgnored private var process: StreamingProcess?
    @ObservationIgnored private var promptsAnswered = 0

    func run(dryRun: Bool, prefs: Preferences, since: Date, until: Date) {
        guard !isRunning else { return }
        setupError = nil
        summary = nil
        output = ""
        promptsAnswered = 0

        let command: JiraSyncCommand
        do {
            command = try JiraSyncCommand.make(
                python: prefs.jiraPythonPath, script: prefs.jiraScriptPath, config: prefs.jiraConfigPath,
                since: since, until: until, dryRun: dryRun, verbose: prefs.jiraVerbose)
        } catch {
            setupError = error.localizedDescription
            commandLine = nil
            return
        }

        commandLine = command.commandLine
        let process = StreamingProcess(executable: command.executable, arguments: command.arguments,
                                       workingDirectory: command.workingDirectory)
        process.onOutput = { [weak self] chunk in
            MainActor.assumeIsolated { self?.received(chunk) }
        }
        process.onExit = { [weak self] status in
            MainActor.assumeIsolated { self?.finished(status: status) }
        }
        do {
            try process.start()
        } catch {
            setupError = "Couldn't start the script: \(error.localizedDescription)"
            return
        }
        self.process = process
        isRunning = true
        runningDryRun = dryRun
        lastRunWasDryRun = dryRun
    }

    func stop() {
        process?.terminate()
        isAskingForPassword = false
        passwordInput = ""
    }

    func sendPassword() {
        process?.write(passwordInput + "\n")
        passwordInput = ""
        isAskingForPassword = false
        output += "\n"
    }

    func clear() {
        guard !isRunning else { return }
        output = ""
        summary = nil
        setupError = nil
        commandLine = nil
    }

    private func received(_ chunk: String) {
        output += chunk
        let prompts = output.components(separatedBy: JiraSyncSummary.passwordPrompt).count - 1
        if prompts > promptsAnswered {
            promptsAnswered = prompts
            isAskingForPassword = true
        }
    }

    private func finished(status: Int32) {
        isRunning = false
        isAskingForPassword = false
        passwordInput = ""
        process = nil
        summary = JiraSyncSummary(output: output, exitStatus: status)
    }
}
