import Foundation
import Testing
@testable import MacTimeLogCore

private let utc = TimeZone(identifier: "UTC")!
private var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = utc
    return c
}
private let formatter = LogFormat.makeDateFormatter(timeZone: utc)
private func d(_ s: String) -> Date { formatter.date(from: s)! }

private let sampleLog = """
# a comment line
11-05-2026 08:00   __start__
11-05-2026 10:00   ACME :: ACME-1 code review
11-05-2026 10:30   coffee **
11-05-2026 11:00   ACME :: ACME-1 code review
11-05-2026 11:15   reading news ***
11-05-2026 12:00   Other :: meeting
garbage line that is not an entry
11-06-2026 08:07   __start__
11-06-2026 09:07   ACME :: ACME-2 fix  :: with separator
"""

@Suite struct TaskKindTests {
    @Test func classification() {
        #expect(TaskKind(task: "write code") == .work)
        #expect(TaskKind(task: "lunch **") == .slack)
        #expect(TaskKind(task: "browsing ***") == .ignored)
        #expect(TaskKind(task: "   ") == .ignored)
    }
}

@Suite struct LogFormatTests {
    @Test func parsesEntriesAndSkipsJunk() {
        let entries = LogFormat.parse(sampleLog, formatter: formatter)
        #expect(entries.count == 8)
        #expect(entries[0] == LogEntry(date: d("11-05-2026 08:00"), task: "__start__", project: ""))
        #expect(entries[1].project == "ACME")
        #expect(entries[1].task == "ACME-1 code review")
        #expect(entries[2].project == "")
        #expect(entries[2].kind == .slack)
        // Only the first separator splits project from task.
        #expect(entries[7].project == "ACME")
        #expect(entries[7].task == "ACME-2 fix  :: with separator")
    }

    @Test func writesOriginalFormat() {
        let entry = LogEntry(date: d("11-06-2026 14:47"), task: "ACME-7121 job", project: "ACME")
        #expect(LogFormat.line(for: entry, formatter: formatter) == "11-06-2026 14:47   ACME :: ACME-7121 job")
        let start = LogEntry(date: d("11-06-2026 08:07"), task: LogEntry.dayStartMarker)
        #expect(LogFormat.line(for: start, formatter: formatter) == "11-06-2026 08:07   __start__")
    }

    @Test func appendAddsMissingNewline() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("log.txt")
        let file = try LogFile(url: url, timeZone: utc)
        try Data("11-06-2026 08:07   __start__".utf8).write(to: url)  // no trailing newline
        try file.append(LogEntry(date: d("11-06-2026 09:00"), task: "task", project: "P"))
        try file.append(LogEntry(date: d("11-06-2026 09:30"), task: "break **"))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text == "11-06-2026 08:07   __start__\n11-06-2026 09:00   P :: task\n11-06-2026 09:30   break **\n")
        #expect(try file.read().count == 3)
        try? FileManager.default.removeItem(at: dir)
    }
}

@Suite struct WorkDayTests {
    @Test func boundary() {
        let b = DayBoundary(hour: 6, minute: 0)
        #expect(b.workDayStart(containing: d("11-06-2026 05:59"), calendar: calendar) == d("11-05-2026 06:00"))
        #expect(b.workDayStart(containing: d("11-06-2026 06:00"), calendar: calendar) == d("11-06-2026 06:00"))
        #expect(DayBoundary(string: "07:30") == DayBoundary(hour: 7, minute: 30))
        #expect(DayBoundary(string: "25:00") == nil)
    }

    @Test func sessionTotals() {
        let all = LogFormat.parse(sampleLog, formatter: formatter)
        let start = d("11-05-2026 06:00")
        let session = DaySession(dayStart: start, allEntries: all, now: d("11-05-2026 13:00"))
        #expect(session.rows.count == 6)
        #expect(session.rows[0].duration == nil)
        #expect(session.workSeconds == (120 + 30 + 45) * 60)
        #expect(session.slackSeconds == 30 * 60)

        let now = d("11-05-2026 12:20")
        #expect(session.currentSeconds(at: now) == 20 * 60)
        #expect(session.totals(at: now, pendingTask: "typing").work == session.workSeconds + 20 * 60)
        #expect(session.totals(at: now, pendingTask: "tea **").slack == session.slackSeconds + 20 * 60)
        #expect(session.totals(at: now, pendingTask: "").work == session.workSeconds)
    }
}

@Suite struct StatisticsTests {
    @Test func aggregatesAcrossDays() {
        let all = LogFormat.parse(sampleLog, formatter: formatter)
        let stats = Statistics(entries: all, from: d("11-05-2026 06:00"), to: d("11-07-2026 06:00"), calendar: calendar)
        #expect(stats.days == 2)
        #expect(stats.totalWork == (120 + 30 + 45 + 60) * 60)  // day-start resets the chain
        #expect(stats.totalSlack == 30 * 60)
        #expect(stats.projects.map(\.name) == ["ACME", "Other"])
        #expect(stats.projects[0].tasks.first == ReportLine(title: "ACME-1 code review", seconds: 150 * 60))
        #expect(stats.slacking == [ReportLine(title: "coffee", seconds: 30 * 60)])
        #expect(stats.averageWork == stats.totalWork / 2)

        let pad = { (title: String) in title + String(repeating: " ", count: 72 - title.count) }
        #expect(ReportText.make(stats, calendar: calendar) == """
        ACME:

        \(pad("ACME-1 code review"))02:30
        \(pad("ACME-2 fix  :: with separator"))01:00


        Other:

        \(pad("meeting"))00:45

        Total work done:\t04:15

        By Category:

        \(pad("ACME"))03:30
        \(pad("Other"))00:45

        """)
        #expect(ReportText.suggestedFileName(stats, calendar: calendar) == "2026-11-05 – 2026-11-06.txt")

        let october = Statistics(entries: all, from: d("10-01-2026 06:00"), to: d("11-01-2026 06:00"), calendar: calendar)
        #expect(ReportText.suggestedFileName(october, calendar: calendar) == "2026-10.txt")
        #expect(ReportText.make(october, calendar: calendar).contains("\nTotal work done this month:\t"))

        // "This Month" (month so far) is a month report too; a range crossing into the next month is not.
        let novemberSoFar = Statistics(entries: all, from: d("11-01-2026 06:00"), to: d("11-07-2026 06:00"), calendar: calendar)
        #expect(ReportText.make(novemberSoFar, calendar: calendar).contains("\nTotal work done this month:\t04:15"))
        #expect(ReportText.suggestedFileName(novemberSoFar, calendar: calendar) == "2026-11.txt")
        let crossing = Statistics(entries: all, from: d("10-01-2026 06:00"), to: d("11-07-2026 06:00"), calendar: calendar)
        #expect(ReportText.make(crossing, calendar: calendar).contains("\nTotal work done:\t"))
    }

    @Test func periods() {
        let b = DayBoundary.default
        let today = d("11-06-2026 06:00")  // a Friday
        func r(_ p: ReportPeriod) -> (Date, Date) {
            let x = p.range(workDayStart: today, boundary: b, customFrom: d("10-01-2026 12:00"),
                            customTo: d("10-31-2026 12:00"), calendar: calendar)
            return (x.from, x.to)
        }
        #expect(r(.today) == (today, d("11-07-2026 06:00")))
        #expect(r(.yesterday) == (d("11-05-2026 06:00"), today))
        #expect(r(.currentWeek) == (d("11-02-2026 06:00"), d("11-07-2026 06:00")))
        #expect(r(.previousWeek) == (d("10-26-2026 06:00"), d("11-02-2026 06:00")))
        #expect(r(.currentMonth) == (d("11-01-2026 06:00"), d("11-07-2026 06:00")))
        #expect(r(.previousMonth) == (d("10-01-2026 06:00"), d("11-01-2026 06:00")))
        #expect(r(.last10Days) == (d("10-28-2026 06:00"), d("11-07-2026 06:00")))
        #expect(r(.custom) == (d("10-01-2026 06:00"), d("11-01-2026 06:00")))
    }
}

@Suite struct ProjectsAndAutocompleteTests {
    @Test func seedsProjectsFromLog() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let all = LogFormat.parse(sampleLog, formatter: formatter)
        #expect(ProjectStore.load(from: url, seedEntries: all) == ["ACME", "Default", "Other"])
        try ProjectStore.save(["X"], to: url)
        #expect(ProjectStore.load(from: url, seedEntries: all) == ["X"])
        #expect(throws: ProjectStore.ValidationError.duplicate) { try ProjectStore.validate("acme", existing: ["ACME"]) }
        #expect(throws: ProjectStore.ValidationError.invalidCharacters) { try ProjectStore.validate("a::b", existing: []) }
        try? FileManager.default.removeItem(at: url)
    }

    @Test func suggestionsByFrequency() {
        let all = LogFormat.parse(sampleLog, formatter: formatter)
        let s = Autocomplete.suggestions(from: all, project: "ACME")
        #expect(s.first == "ACME-1 code review")
        #expect(s.contains("coffee **"))
        #expect(!s.contains("meeting"))
        #expect(!s.contains("__start__"))
        #expect(Autocomplete.completion(for: "acme-2", in: s) == "ACME-2 fix  :: with separator")
    }
}

@Suite struct PreferencesTests {
    @Test func importsLegacyIniAndPersists() {
        let suite = "mactimelog.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = Preferences(defaults: defaults)
        prefs.importLegacy(ini: """
        [root]
        selectedproject = ACME
        showhelpmessageonstart = False
        shownotification = True
        workdaylength = 27000
        workendtime = 05:30
        """)
        #expect(prefs.selectedProject == "ACME")
        #expect(prefs.showHelpOnStart == false)
        #expect(prefs.remindersEnabled == true)
        #expect(prefs.workDayHours == 7.5)
        #expect(prefs.dayBoundary == DayBoundary(hour: 5, minute: 30))

        let reloaded = Preferences(defaults: defaults)
        #expect(reloaded.selectedProject == "ACME")
        #expect(reloaded.workDayLength == 27000)
    }
}

/// Parses the real log of the original app (read-only), if present on this machine.
@Suite struct RealLogTests {
    @Test func parsesEveryEntryLineOfExistingLog() throws {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacTimeLog/log.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let entryLines = text.split(whereSeparator: \.isNewline).filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("#")
        }
        let entries = LogFormat.parse(text, formatter: LogFormat.makeDateFormatter())
        #expect(entries.count == entryLines.count)
    }
}

@Suite struct ReportEmailTests {
    @Test func subjectFromRange() {
        let october = ReportEmail.subject(template: ReportEmail.defaultSubjectTemplate,
                                          from: d("10-01-2026 06:00"), to: d("11-01-2026 06:00"), calendar: calendar)
        #expect(october == "Monthly report (2026/10)")
        let custom = ReportEmail.subject(template: "Report {from} – {to}",
                                         from: d("11-02-2026 06:00"), to: d("11-07-2026 06:00"), calendar: calendar)
        #expect(custom == "Report 2026-11-02 – 2026-11-06")
    }

    @Test func parsesAddressList() {
        #expect(ReportEmail.addresses("reports@example.com") == ["reports@example.com"])
        #expect(ReportEmail.addresses(" a@example.com, b@example.org;c@example.net ") == ["a@example.com", "b@example.org", "c@example.net"])
        #expect(ReportEmail.addresses("  ").isEmpty)
    }
}
