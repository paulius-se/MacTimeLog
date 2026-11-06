import Foundation
import Observation

/// User preferences, persisted in `UserDefaults`. On first launch values are imported
/// from the original app's `user_prefs.ini`.
@Observable
public final class Preferences {
    enum Key {
        static let workDayHours = "workDayHours"
        static let dayBoundary = "dayBoundary"
        static let selectedProject = "selectedProject"
        static let showWorkTill = "showWorkTill"
        static let showEntryTime = "showEntryTime"
        static let entryTimeFormat = "entryTimeFormat"
        static let showHelpOnStart = "showHelpOnStart"
        static let remindersEnabled = "remindersEnabled"
        static let reminderAfterMinutes = "reminderAfterMinutes"
        static let reminderRepeatMinutes = "reminderRepeatMinutes"
        static let reminderSound = "reminderSound"
        static let showMenuBarItem = "showMenuBarItem"
        static let didImportLegacy = "didImportLegacyPreferences"
        static let jiraPython = "jiraPythonPath"
        static let jiraScript = "jiraScriptPath"
        static let jiraConfig = "jiraConfigPath"
        static let jiraVerbose = "jiraVerbose"
        static let emailRecipients = "emailRecipients"
        static let emailSender = "emailSender"
        static let emailSubject = "emailSubjectTemplate"
    }

    public static let defaultJiraPython = "~/gtimelog2jira/env/bin/python"
    public static let defaultJiraScript = "~/gtimelog2jira/gtimelog2jira.py"
    public static let defaultJiraConfig = "~/gtimelog2jira/gtimelogrc"

    @ObservationIgnored private let defaults: UserDefaults

    public var workDayHours: Double { didSet { defaults.set(workDayHours, forKey: Key.workDayHours) } }
    /// `"HH:mm"` — when a new working day begins.
    public var dayBoundaryString: String { didSet { defaults.set(dayBoundaryString, forKey: Key.dayBoundary) } }
    public var selectedProject: String { didSet { defaults.set(selectedProject, forKey: Key.selectedProject) } }
    public var showWorkTill: Bool { didSet { defaults.set(showWorkTill, forKey: Key.showWorkTill) } }
    public var showEntryTime: Bool { didSet { defaults.set(showEntryTime, forKey: Key.showEntryTime) } }
    /// `DateFormatter` pattern, e.g. `'at' HH:mm`.
    public var entryTimeFormat: String { didSet { defaults.set(entryTimeFormat, forKey: Key.entryTimeFormat) } }
    public var showHelpOnStart: Bool { didSet { defaults.set(showHelpOnStart, forKey: Key.showHelpOnStart) } }
    public var remindersEnabled: Bool { didSet { defaults.set(remindersEnabled, forKey: Key.remindersEnabled) } }
    public var reminderAfterMinutes: Int { didSet { defaults.set(reminderAfterMinutes, forKey: Key.reminderAfterMinutes) } }
    public var reminderRepeatMinutes: Int { didSet { defaults.set(reminderRepeatMinutes, forKey: Key.reminderRepeatMinutes) } }
    public var reminderSound: Bool { didSet { defaults.set(reminderSound, forKey: Key.reminderSound) } }
    public var showMenuBarItem: Bool { didSet { defaults.set(showMenuBarItem, forKey: Key.showMenuBarItem) } }
    public var didImportLegacy: Bool { didSet { defaults.set(didImportLegacy, forKey: Key.didImportLegacy) } }
    /// gtimelog2jira integration: Python interpreter (usually the script's virtualenv).
    public var jiraPythonPath: String { didSet { defaults.set(jiraPythonPath, forKey: Key.jiraPython) } }
    public var jiraScriptPath: String { didSet { defaults.set(jiraScriptPath, forKey: Key.jiraScript) } }
    /// Absolute, `~`-prefixed, or relative to the script's folder.
    public var jiraConfigPath: String { didSet { defaults.set(jiraConfigPath, forKey: Key.jiraConfig) } }
    public var jiraVerbose: Bool { didSet { defaults.set(jiraVerbose, forKey: Key.jiraVerbose) } }
    /// Report email: comma-separated recipients, sending account address, subject template.
    public var emailRecipients: String { didSet { defaults.set(emailRecipients, forKey: Key.emailRecipients) } }
    public var emailSender: String { didSet { defaults.set(emailSender, forKey: Key.emailSender) } }
    public var emailSubjectTemplate: String { didSet { defaults.set(emailSubjectTemplate, forKey: Key.emailSubject) } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func value<T>(_ key: String, _ fallback: T) -> T { defaults.object(forKey: key) as? T ?? fallback }
        workDayHours = value(Key.workDayHours, 8.0)
        dayBoundaryString = value(Key.dayBoundary, DayBoundary.default.string)
        selectedProject = value(Key.selectedProject, LogEntry.defaultProject)
        showWorkTill = value(Key.showWorkTill, true)
        showEntryTime = value(Key.showEntryTime, false)
        entryTimeFormat = value(Key.entryTimeFormat, "'at' HH:mm")
        showHelpOnStart = value(Key.showHelpOnStart, true)
        remindersEnabled = value(Key.remindersEnabled, false)
        reminderAfterMinutes = value(Key.reminderAfterMinutes, 40)
        reminderRepeatMinutes = value(Key.reminderRepeatMinutes, 10)
        reminderSound = value(Key.reminderSound, false)
        showMenuBarItem = value(Key.showMenuBarItem, true)
        didImportLegacy = value(Key.didImportLegacy, false)
        jiraPythonPath = value(Key.jiraPython, Self.defaultJiraPython)
        jiraScriptPath = value(Key.jiraScript, Self.defaultJiraScript)
        jiraConfigPath = value(Key.jiraConfig, Self.defaultJiraConfig)
        jiraVerbose = value(Key.jiraVerbose, false)
        emailRecipients = value(Key.emailRecipients, ReportEmail.defaultRecipients)
        emailSender = value(Key.emailSender, ReportEmail.defaultSender)
        emailSubjectTemplate = value(Key.emailSubject, ReportEmail.defaultSubjectTemplate)
    }

    public var dayBoundary: DayBoundary {
        get { DayBoundary(string: dayBoundaryString) ?? .default }
        set { dayBoundaryString = newValue.string }
    }

    public var workDayLength: TimeInterval { workDayHours * 3600 }

    /// Applies values from the original app's `user_prefs.ini` (Python ConfigParser format).
    public func importLegacy(ini: String) {
        let values = LegacyPreferences.parse(ini)
        if let seconds = values["workdaylength"].flatMap(Double.init), seconds > 0 {
            workDayHours = seconds / 3600
        }
        if let boundary = values["workendtime"].flatMap(DayBoundary.init(string:)) {
            dayBoundary = boundary
        }
        if let project = values["selectedproject"], !project.isEmpty {
            selectedProject = project
        }
        if let v = values["showworktill"].flatMap(LegacyPreferences.bool) { showWorkTill = v }
        if let v = values["showdatetime"].flatMap(LegacyPreferences.bool) { showEntryTime = v }
        if let v = values["showhelpmessageonstart"].flatMap(LegacyPreferences.bool) { showHelpOnStart = v }
        if let v = values["shownotification"].flatMap(LegacyPreferences.bool) { remindersEnabled = v }
        if let v = values["soundonnotification"].flatMap(LegacyPreferences.bool) { reminderSound = v }
        if let v = values["notificationtime"].flatMap(Int.init), v > 0 { reminderAfterMinutes = v }
        if let v = values["notificationrepeattime"].flatMap(Int.init), v > 0 { reminderRepeatMinutes = v }
    }
}

public enum LegacyPreferences {
    /// Returns lower-cased keys of the `[root]` section.
    public static func parse(_ ini: String) -> [String: String] {
        var result: [String: String] = [:]
        var inRoot = false
        for raw in ini.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("[") {
                inRoot = line.lowercased() == "[root]"
                continue
            }
            guard inRoot, let sep = line.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let key = line[..<sep].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
            result[key] = value
        }
        return result
    }

    static func bool(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "1", "yes", "true", "on": true
        case "0", "no", "false", "off": false
        default: nil
        }
    }
}
