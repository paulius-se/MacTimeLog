import Foundation

/// Kind of an activity, derived from its text exactly like the original app did:
/// empty or containing `***` → ignored, containing `**` → slacking, anything else → work.
public enum TaskKind: String, Sendable, Equatable {
    case work
    case slack
    case ignored

    public init(task: String) {
        let trimmed = task.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || task.contains("***") {
            self = .ignored
        } else if task.contains("**") {
            self = .slack
        } else {
            self = .work
        }
    }
}

/// One line of the MacTimeLog log file. The date marks the moment the activity *ended*.
public struct LogEntry: Equatable, Sendable {
    /// Marker written as the first entry of every working day.
    public static let dayStartMarker = "__start__"
    /// Project name used by the original app when nothing else was chosen.
    public static let defaultProject = "Default"

    public var date: Date
    public var task: String
    /// Empty when the entry has no project (day start, slacking, ignored entries).
    public var project: String

    public init(date: Date, task: String, project: String = "") {
        self.date = date
        self.task = task
        self.project = project
    }

    public var isDayStart: Bool { task == Self.dayStartMarker }
    public var kind: TaskKind { TaskKind(task: task) }
}

/// Splits a list of log entries into durations. The time of an activity is the
/// interval since the previous entry; a day-start marker resets the chain.
struct DurationTally {
    private(set) var previous: Date?

    mutating func feed(_ entry: LogEntry) -> TimeInterval? {
        defer { previous = entry.date }
        guard !entry.isDayStart, let previous else { return nil }
        return max(0, entry.date.timeIntervalSince(previous))
    }
}

public enum DurationFormat {
    /// `05:07` — zero-padded hours, as shown in the original app.
    public static func clock(_ seconds: TimeInterval) -> String {
        let (h, m) = hoursMinutes(seconds)
        return String(format: "%02d:%02d", h, m)
    }

    /// `5:07` — used in exported text reports.
    public static func short(_ seconds: TimeInterval) -> String {
        let (h, m) = hoursMinutes(seconds)
        return String(format: "%d:%02d", h, m)
    }

    static func hoursMinutes(_ seconds: TimeInterval) -> (Int, Int) {
        let total = max(0, Int(seconds))
        return (total / 3600, total % 3600 / 60)
    }
}
