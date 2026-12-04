import Foundation

public struct ReportLine: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let seconds: TimeInterval
}

public struct ProjectReport: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let total: TimeInterval
    public let tasks: [ReportLine]
}

/// Aggregated time for a date range (the original `stats.Statistics`).
public struct Statistics: Sendable {
    public static let noProjectTitle = "No project"

    public let from: Date
    public let to: Date
    public let days: Int
    public let totalWork: TimeInterval
    public let totalSlack: TimeInterval
    /// Work grouped by project, each with its tasks. Sorted by time, descending.
    public let projects: [ProjectReport]
    public let slacking: [ReportLine]

    public var averageWork: TimeInterval { totalWork / Double(days) }
    public var averageSlack: TimeInterval { totalSlack / Double(days) }
    public var projectLines: [ReportLine] { projects.map { ReportLine(title: $0.name, seconds: $0.total) } }
    public var isEmpty: Bool { totalWork == 0 && totalSlack == 0 }

    /// - Parameters: `from`/`to` are inclusive bounds, as in the original app.
    public init(entries: [LogEntry], from: Date, to: Date, calendar: Calendar = .current) {
        self.from = from
        self.to = to
        self.days = max(1, calendar.dateComponents([.day], from: from, to: to).day ?? 1)

        var tally = DurationTally()
        var work: TimeInterval = 0
        var slack: TimeInterval = 0
        var tasksByProject: [String: [String: TimeInterval]] = [:]
        var slackByTitle: [String: TimeInterval] = [:]

        for entry in entries where entry.date >= from && entry.date <= to {
            guard let seconds = tally.feed(entry), seconds > 0 else { continue }
            switch entry.kind {
            case .work:
                work += seconds
                let project = entry.project.isEmpty ? Self.noProjectTitle : entry.project
                tasksByProject[project, default: [:]][entry.task, default: 0] += seconds
            case .slack:
                slack += seconds
                let title = entry.task.replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespaces)
                slackByTitle[title, default: 0] += seconds
            case .ignored:
                break
            }
        }

        totalWork = work
        totalSlack = slack
        projects = tasksByProject.map { name, tasks in
            let lines = Self.sorted(tasks)
            return ProjectReport(name: name, total: lines.reduce(0) { $0 + $1.seconds }, tasks: lines)
        }
        .sorted { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }
        slacking = Self.sorted(slackByTitle)
    }

    private static func sorted(_ dict: [String: TimeInterval]) -> [ReportLine] {
        dict.map { ReportLine(title: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.title < $1.title }
    }
}

/// Predefined report periods. Ranges are anchored to working days (see `DayBoundary`).
public enum ReportPeriod: String, CaseIterable, Identifiable, Sendable {
    case today, yesterday, currentWeek, previousWeek, currentMonth, previousMonth
    case last10Days, last20Days, last30Days, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .currentWeek: "This Week"
        case .previousWeek: "Last Week"
        case .currentMonth: "This Month"
        case .previousMonth: "Last Month"
        case .last10Days: "Last 10 Days"
        case .last20Days: "Last 20 Days"
        case .last30Days: "Last 30 Days"
        case .custom: "Custom"
        }
    }

    /// - Parameters:
    ///   - workDayStart: start of the current working day.
    ///   - customFrom/customTo: calendar days (inclusive) used for `.custom`.
    public func range(workDayStart today: Date, boundary: DayBoundary,
                      customFrom: Date, customTo: Date,
                      calendar: Calendar = .current) -> (from: Date, to: Date) {
        func add(_ days: Int, to date: Date) -> Date {
            calendar.date(byAdding: .day, value: days, to: date) ?? date
        }
        let tomorrow = add(1, to: today)
        // Monday-based weekday index, 0 = Monday ... 6 = Sunday.
        let weekdayIndex = (calendar.component(.weekday, from: today) + 5) % 7
        let weekStart = add(-weekdayIndex, to: today)
        let monthStart = add(-(calendar.component(.day, from: today) - 1), to: today)

        switch self {
        case .today: return (today, tomorrow)
        case .yesterday: return (add(-1, to: today), today)
        case .currentWeek: return (weekStart, tomorrow)
        case .previousWeek: return (add(-7, to: weekStart), weekStart)
        case .currentMonth: return (monthStart, tomorrow)
        case .previousMonth:
            let previous = calendar.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
            return (previous, monthStart)
        case .last10Days: return (add(-9, to: today), tomorrow)
        case .last20Days: return (add(-19, to: today), tomorrow)
        case .last30Days: return (add(-29, to: today), tomorrow)
        case .custom:
            let start = boundary.start(ofDay: customFrom, calendar: calendar)
            let end = add(1, to: boundary.start(ofDay: customTo, calendar: calendar))
            return (start, max(start, end))
        }
    }
}

/// Plain-text report in the format of the monthly reports in ~/reports
/// (e.g. `2026-10.txt`), with all durations aligned in one column:
///
///     ACME:
///
///     ACME-SUPP code reviews                   05:02
///     ...
///
///     Total work done this month:<TAB>179:22
///
///     By Category:
///
///     ACME                                     179:22
public enum ReportText {
    public static func make(_ stats: Statistics, calendar: Calendar = .current) -> String {
        let totalTitle = isCalendarMonth(stats, calendar: calendar)
            ? "Total work done this month:" : "Total work done:"

        let titles = stats.projects.flatMap { $0.tasks.map(\.title) + [$0.name] }
        let width = max(70, titles.map(\.count).max() ?? 0) + 2
        func row(_ title: String, _ seconds: TimeInterval) -> String {
            title + String(repeating: " ", count: width - title.count) + DurationFormat.clock(seconds)
        }

        var out: [String] = []
        for project in stats.projects {
            if !out.isEmpty { out += ["", ""] }
            out += ["\(project.name):", ""]
            out += project.tasks.map { row($0.title, $0.seconds) }
        }
        out += ["", totalTitle + "\t" + DurationFormat.clock(stats.totalWork)]
        out += ["", "By Category:", ""]
        out += stats.projects.map { row($0.name, $0.total) }
        return out.joined(separator: "\n") + "\n"
    }

    /// Suggested file name: `2026-10.txt` for a month report, otherwise
    /// `2026-10-01 – 2026-10-15.txt` (last day inclusive).
    public static func suggestedFileName(_ stats: Statistics, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if isCalendarMonth(stats, calendar: calendar) {
            formatter.dateFormat = "yyyy-MM"
            return formatter.string(from: stats.from) + ".txt"
        }
        formatter.dateFormat = "yyyy-MM-dd"
        let lastDay = calendar.date(byAdding: .day, value: -1, to: stats.to) ?? stats.to
        let first = formatter.string(from: stats.from)
        let last = formatter.string(from: lastDay)
        return (first == last ? first : "\(first) – \(last)") + ".txt"
    }

    /// True for a month report: the range starts on the 1st and doesn't go past that month.
    /// Covers both a complete month ("Last Month") and the month so far ("This Month").
    static func isCalendarMonth(_ stats: Statistics, calendar: Calendar) -> Bool {
        guard calendar.component(.day, from: stats.from) == 1,
              let nextMonth = calendar.date(byAdding: .month, value: 1, to: stats.from) else { return false }
        return stats.to <= nextMonth
    }
}
