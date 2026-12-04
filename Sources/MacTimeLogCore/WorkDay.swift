import Foundation

/// Time of day at which a new working day begins (the original `workEndTime`, default 06:00).
/// Anything logged before it belongs to the previous working day.
public struct DayBoundary: Equatable, Sendable {
    public var hour: Int
    public var minute: Int

    public static let `default` = DayBoundary(hour: 6, minute: 0)

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    /// Parses `"HH:mm"`.
    public init?(string: String) {
        let parts = string.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let m = Int(parts[1].trimmingCharacters(in: .whitespaces)),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        self.init(hour: h, minute: m)
    }

    public var string: String { String(format: "%02d:%02d", hour, minute) }

    /// The boundary moment on the calendar day of `day`.
    public func start(ofDay day: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    /// Start of the working day that contains `date`.
    public func workDayStart(containing date: Date, calendar: Calendar = .current) -> Date {
        let sameDay = start(ofDay: date, calendar: calendar)
        if date < sameDay {
            return calendar.date(byAdding: .day, value: -1, to: sameDay) ?? sameDay
        }
        return sameDay
    }
}

/// The entries of the current working day with running totals (the original `Tasks` + `Timings`).
public struct DaySession: Sendable {
    public struct Row: Identifiable, Sendable, Equatable {
        public let id: Int
        public let entry: LogEntry
        /// `nil` for the day-start marker (and for a first entry without one).
        public let duration: TimeInterval?
    }

    public struct Totals: Sendable, Equatable {
        public var work: TimeInterval
        public var slack: TimeInterval
        /// Time since the last entry — the activity being done right now.
        public var current: TimeInterval
        /// Kind of the activity currently typed in the input field.
        public var pendingKind: TaskKind
    }

    public let dayStart: Date
    public private(set) var rows: [Row] = []
    public private(set) var workSeconds: TimeInterval = 0
    public private(set) var slackSeconds: TimeInterval = 0
    private var tally = DurationTally()

    public init(dayStart: Date, entries: [LogEntry] = []) {
        self.dayStart = dayStart
        for entry in entries { append(entry) }
    }

    /// Entries of `all` that belong to the working day starting at `dayStart`, up to `now`.
    public init(dayStart: Date, allEntries: [LogEntry], now: Date) {
        self.init(dayStart: dayStart, entries: allEntries.filter { $0.date >= dayStart && $0.date <= now })
    }

    public var isStarted: Bool { !rows.isEmpty }
    public var lastEntryDate: Date? { tally.previous }

    @discardableResult
    public mutating func append(_ entry: LogEntry) -> Row {
        let duration = tally.feed(entry)
        if let duration {
            switch entry.kind {
            case .work: workSeconds += duration
            case .slack: slackSeconds += duration
            case .ignored: break
            }
        }
        let row = Row(id: rows.count, entry: entry, duration: duration)
        rows.append(row)
        return row
    }

    public func currentSeconds(at now: Date) -> TimeInterval {
        guard let last = tally.previous else { return 0 }
        return max(0, now.timeIntervalSince(last))
    }

    /// Totals including the running activity, attributed according to what is typed
    /// in the input field — just like the original app.
    public func totals(at now: Date, pendingTask: String) -> Totals {
        let current = currentSeconds(at: now)
        let kind = TaskKind(task: pendingTask)
        return Totals(
            work: workSeconds + (kind == .work ? current : 0),
            slack: slackSeconds + (kind == .slack ? current : 0),
            current: current,
            pendingKind: kind
        )
    }
}
