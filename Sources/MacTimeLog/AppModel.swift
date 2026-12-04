import AppKit
import Observation
import MacTimeLogCore

enum WindowID {
    static let main = "main"
    static let reports = "reports"
    static let jira = "jira"
}

/// Central app state: the log, today's session, projects and the 1-second clock.
@MainActor
@Observable
final class AppModel {
    /// The app has exactly one model (SwiftUI's `@State` isn't usable with Command Line Tools-only builds).
    static let shared = AppModel()

    let prefs: Preferences
    let jira = JiraSyncController()
    @ObservationIgnored private let logFile: LogFile?
    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored var openWindowHandler: ((String) -> Void)?
    @ObservationIgnored private var lastModification: Date?
    @ObservationIgnored private var lastReminder = Date()
    @ObservationIgnored private var timer: Timer?

    /// Every entry of the log file, in file order.
    private(set) var entries: [LogEntry] = []
    private(set) var session: DaySession
    private(set) var projects: [String] = []
    private(set) var suggestions: [String] = []
    /// Updated every second; views that show running counters read it.
    private(set) var now = Date()
    /// Text currently typed in the activity field.
    var input = ""
    /// Bumped to move keyboard focus into the activity field.
    private(set) var focusRequest = 0
    var errorMessage: String?
    /// Custom date range of the Reports window (kept while the window is closed).
    var reportCustomFrom = Date()
    var reportCustomTo = Date()

    private init() {
        let prefs = Preferences()
        if !prefs.didImportLegacy {
            if let ini = try? String(contentsOf: AppPaths.legacyPreferencesFile, encoding: .utf8) {
                prefs.importLegacy(ini: ini)
            }
            prefs.didImportLegacy = true
        }
        self.prefs = prefs

        var openError: String?
        do {
            logFile = try LogFile(url: AppPaths.logFile)
        } catch {
            logFile = nil
            openError = "Can't open the log file at \(AppPaths.logFile.path): \(error.localizedDescription)"
        }
        session = DaySession(dayStart: prefs.dayBoundary.workDayStart(containing: Date()))
        errorMessage = openError

        reloadFromDisk()
        projects = ProjectStore.load(from: AppPaths.projectsFile, seedEntries: entries)
        if !projects.contains(prefs.selectedProject) {
            if prefs.selectedProject.isEmpty {
                prefs.selectedProject = projects.first ?? LogEntry.defaultProject
            } else {
                addProjectSilently(prefs.selectedProject)
            }
        }
        refreshSuggestions()

        notifier.onClick = { [weak self] in self?.showMainWindow() }
        notifier.configure()
        if prefs.remindersEnabled { notifier.requestAuthorization() }
        startTimer()
    }

    // MARK: - Derived state

    var selectedProject: String {
        get { prefs.selectedProject }
        set {
            prefs.selectedProject = newValue
            refreshSuggestions()
        }
    }

    struct LiveTotals {
        var work: TimeInterval
        var slack: TimeInterval
        var current: TimeInterval
        var left: TimeInterval
        var workTill: Date
        var pendingKind: TaskKind
    }

    var totals: LiveTotals {
        let t = session.totals(at: now, pendingTask: input)
        let left = max(0, prefs.workDayLength - t.work)
        return LiveTotals(work: t.work, slack: t.slack, current: t.current, left: left,
                          workTill: now.addingTimeInterval(left), pendingKind: t.pendingKind)
    }

    var dataDirectory: URL { AppPaths.dataDirectory }

    // MARK: - Actions

    /// Start button / Return on an empty day.
    func startDay() {
        rolloverIfNeeded()
        guard !session.isStarted else { return }
        if prefs.showHelpOnStart { showStartHelp() }
        append(LogEntry(date: LogFile.truncatedToMinute(Date()), task: LogEntry.dayStartMarker))
        focusRequest += 1
    }

    /// Done button / Return in the activity field.
    func submit() {
        rolloverIfNeeded()
        guard session.isStarted else {
            startDay()
            return
        }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let project = TaskKind(task: text) == .work ? selectedProject : ""
        if append(LogEntry(date: LogFile.truncatedToMinute(Date()), task: text, project: project)) {
            input = ""
        }
        focusRequest += 1
    }

    func addProject(_ name: String) throws {
        let clean = try ProjectStore.validate(name, existing: projects)
        projects = ProjectStore.normalized(projects + [clean])
        saveProjects()
    }

    func removeProject(_ name: String) {
        guard projects.count > 1 else { return }
        projects.removeAll { $0 == name }
        if selectedProject == name { selectedProject = projects.first ?? LogEntry.defaultProject }
        saveProjects()
    }

    func openLogFile() {
        NSWorkspace.shared.open(AppPaths.logFile)
    }

    func revealDataFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([AppPaths.logFile])
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openWindowHandler?(WindowID.main)
        focusRequest += 1
    }

    func open(window id: String) {
        NSApp.activate(ignoringOtherApps: true)
        openWindowHandler?(id)
    }

    func sendTestReminder() {
        notifier.requestAuthorization()
        notifier.send(body: "Test notification — what are you working on?", sound: prefs.reminderSound)
    }

    func reloadFromDisk() {
        guard let logFile else { return }
        do {
            entries = try logFile.read()
            lastModification = logFile.modificationDate
        } catch {
            errorMessage = "Can't read the log file: \(error.localizedDescription)"
        }
        rebuildSession()
        refreshSuggestions()
    }

    // MARK: - Internals

    @discardableResult
    private func append(_ entry: LogEntry) -> Bool {
        guard let logFile else {
            errorMessage = "The log file isn't available, so the entry was not saved."
            return false
        }
        do {
            try logFile.append(entry)
        } catch {
            errorMessage = "Couldn't write to the log file: \(error.localizedDescription)"
            return false
        }
        lastModification = logFile.modificationDate
        entries.append(entry)
        session.append(entry)
        refreshSuggestions()
        return true
    }

    private func rebuildSession() {
        now = Date()
        let start = prefs.dayBoundary.workDayStart(containing: now)
        session = DaySession(dayStart: start, allEntries: entries, now: now)
    }

    private func rolloverIfNeeded() {
        if prefs.dayBoundary.workDayStart(containing: Date()) != session.dayStart {
            rebuildSession()
        }
    }

    private func refreshSuggestions() {
        suggestions = Autocomplete.suggestions(from: entries, project: selectedProject)
    }

    private func saveProjects() {
        do {
            try ProjectStore.save(projects, to: AppPaths.projectsFile)
        } catch {
            errorMessage = "Couldn't save projects: \(error.localizedDescription)"
        }
    }

    private func addProjectSilently(_ name: String) {
        guard let clean = try? ProjectStore.validate(name, existing: projects) else { return }
        projects = ProjectStore.normalized(projects + [clean])
        saveProjects()
    }

    private func startTimer() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        now = Date()
        // Pick up edits made to the log in a text editor.
        if let logFile, let modified = logFile.modificationDate, modified != lastModification {
            reloadFromDisk()
        } else {
            rolloverIfNeeded()
        }
        checkReminder()
    }

    /// "What are you working on?" reminder when the current activity runs too long.
    private func checkReminder() {
        guard prefs.remindersEnabled, session.isStarted else {
            lastReminder = now
            return
        }
        let idleMinutes = session.currentSeconds(at: now) / 60
        let sinceLast = now.timeIntervalSince(lastReminder) / 60
        if idleMinutes >= Double(prefs.reminderAfterMinutes) && sinceLast >= Double(prefs.reminderRepeatMinutes) {
            notifier.send(body: "What are you working on?", sound: prefs.reminderSound)
            lastReminder = now
        }
    }

    private func showStartHelp() {
        let alert = NSAlert()
        alert.messageText = "Your working day has started!"
        alert.informativeText = """
        Now do your work (e.g. read mail). When you finish an activity, come back to \
        MacTimeLog, type what you did and press Return. The time since the previous entry \
        is attributed to it.

        Add two asterisks (**) to mark slacking, e.g. "lunch **". \
        Three asterisks (***) mark time that shouldn't be counted at all.
        """
        alert.addButton(withTitle: "OK")
        alert.showsSuppressionButton = true
        alert.runModal()
        if alert.suppressionButton?.state == .on {
            prefs.showHelpOnStart = false
        }
    }
}
