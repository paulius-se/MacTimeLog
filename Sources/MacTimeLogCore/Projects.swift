import Foundation

/// The project list, stored as `projects.json` next to the log. It replaces the old
/// Durus `projects` database; when missing, it is seeded from project names found in the log.
public enum ProjectStore {
    private struct FileFormat: Codable { var projects: [String] }

    public enum ValidationError: LocalizedError, Equatable {
        case empty, invalidCharacters, duplicate

        public var errorDescription: String? {
            switch self {
            case .empty: "Project name can't be empty."
            case .invalidCharacters: "Project name can't contain \"\(LogFormat.projectSeparator)\" or line breaks."
            case .duplicate: "A project with this name already exists."
            }
        }
    }

    public static func load(from url: URL, seedEntries: [LogEntry]) -> [String] {
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(FileFormat.self, from: data),
           !decoded.projects.isEmpty {
            return normalized(decoded.projects)
        }
        let fromLog = seedEntries.filter { $0.kind == .work && !$0.isDayStart }.map(\.project)
        let seeded = normalized(fromLog + [LogEntry.defaultProject])
        try? save(seeded, to: url)
        return seeded
    }

    public static func save(_ projects: [String], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(FileFormat(projects: projects)).write(to: url, options: .atomic)
    }

    /// Returns the cleaned-up name, or throws if it can't be added to `existing`.
    public static func validate(_ name: String, existing: [String]) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ValidationError.empty }
        guard !trimmed.contains(LogFormat.projectSeparator), !trimmed.contains(where: \.isNewline) else {
            throw ValidationError.invalidCharacters
        }
        guard !existing.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            throw ValidationError.duplicate
        }
        return trimmed
    }

    public static func normalized(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// Autocomplete suggestions learned from the log (replaces the old Durus autocomplete store).
public enum Autocomplete {
    /// Work tasks of `project` first, then slacking/ignored activities. Within each group,
    /// most frequently used first; ties go to the most recently used.
    public static func suggestions(from entries: [LogEntry], project: String, limit: Int = 500) -> [String] {
        struct Stat { var count = 0; var lastIndex = 0 }
        var work: [String: Stat] = [:]
        var other: [String: Stat] = [:]

        for (index, entry) in entries.enumerated() where !entry.isDayStart {
            let task = entry.task.trimmingCharacters(in: .whitespaces)
            guard !task.isEmpty else { continue }
            if entry.kind == .work {
                guard entry.project == project else { continue }
                work[task, default: Stat()].count += 1
                work[task]!.lastIndex = index
            } else {
                other[task, default: Stat()].count += 1
                other[task]!.lastIndex = index
            }
        }

        func ordered(_ dict: [String: Stat]) -> [String] {
            dict.sorted {
                $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.value.lastIndex > $1.value.lastIndex
            }.map(\.key)
        }
        return Array((ordered(work) + ordered(other)).prefix(limit))
    }

    /// Inline completion: the first suggestion starting with `prefix` (case-insensitive).
    public static func completion(for prefix: String, in suggestions: [String]) -> String? {
        guard !prefix.isEmpty else { return nil }
        return suggestions.first { $0.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil }
    }
}
