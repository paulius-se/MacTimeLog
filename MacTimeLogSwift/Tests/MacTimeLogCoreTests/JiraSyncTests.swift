import Foundation
import Testing
@testable import MacTimeLogCore

@Suite struct JiraSyncTests {
    private func makeFixture() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("env/bin"), withIntermediateDirectories: true)
        let python = dir.appendingPathComponent("env/bin/python")
        try Data("#!/bin/sh\n".utf8).write(to: python)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.path)
        try Data().write(to: dir.appendingPathComponent("gtimelog2jira.py"))
        try Data().write(to: dir.appendingPathComponent("gtimelogrc"))
        return dir
    }

    @Test func buildsCommandLikeTheManualOne() throws {
        let dir = try makeFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
        let since = cal.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 6))!
        let until = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 6))!

        let cmd = try JiraSyncCommand.make(
            python: dir.path + "/env/bin/python", script: dir.path + "/gtimelog2jira.py",
            config: "./gtimelogrc",  // relative to the script folder
            since: since, until: until, dryRun: true, verbose: true, calendar: cal)

        #expect(cmd.executable.path == dir.path + "/env/bin/python")
        #expect(cmd.workingDirectory.path == dir.path)
        #expect(cmd.arguments == [dir.path + "/gtimelog2jira.py", "-c", dir.path + "/gtimelogrc",
                                  "--since", "2026-10-01", "--until", "2026-11-01", "--dry-run", "-v"])
    }

    @Test func reportsMissingFiles() throws {
        let dir = try makeFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        #expect(throws: JiraSyncCommand.SetupError.self) {
            try JiraSyncCommand.make(python: "/nonexistent/python", script: dir.path + "/gtimelog2jira.py",
                                     config: dir.path + "/gtimelogrc", since: now, until: now.addingTimeInterval(86400),
                                     dryRun: true, verbose: false)
        }
        #expect(throws: JiraSyncCommand.SetupError.emptyRange) {
            try JiraSyncCommand.make(python: dir.path + "/env/bin/python", script: dir.path + "/gtimelog2jira.py",
                                     config: dir.path + "/gtimelogrc", since: now, until: now,
                                     dryRun: true, verbose: false)
        }
    }

    @Test func summarisesOutput() {
        let ok = JiraSyncSummary(output: """

        ADD: ACME-6050   2026-10-01T08:21+03:00   2h  9m: fix
        ADD: ACME-6050   2026-10-01T10:30+03:00      45m: review
        ERR: ACME-9999   2026-10-02T08:00+03:00   1h: Issue does not exist

        TOTALS:
        """, exitStatus: 0)
        #expect(ok.added == 2)
        #expect(ok.errors == 1)
        #expect(!ok.succeeded)

        let configError = JiraSyncSummary(
            output: "Error: Jira username is not specified, set Jira username via gtimelog2jira.username setting.\n",
            exitStatus: 0)
        #expect(configError.failure?.hasPrefix("Jira username is not specified") == true)
    }

    @Test func streamsOutputAndAnswersPasswordPrompt() async throws {
        let script = """
        printf 'Warning: Password input may be echoed.\\nEnter Jira password for me at https://x/: ' >&2
        read pw
        echo "got:$pw ąčę"
        exit 3
        """
        let process = StreamingProcess(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
                                       workingDirectory: nil)
        var output = ""
        let status: Int32 = await withCheckedContinuation { continuation in
            process.onOutput = { chunk in
                output += chunk
                if output.contains(JiraSyncSummary.passwordPrompt), !output.contains("got:") {
                    process.write("secret\n")
                }
            }
            process.onExit = { continuation.resume(returning: $0) }
            try! process.start()
        }
        #expect(status == 3)
        #expect(output.contains("got:secret ąčę"))
    }
}
