import AppKit
import SwiftUI
import MacTimeLogCore

@main
struct MacTimeLogApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("MacTimeLog", id: WindowID.main) {
            MainView()
                .environment(model)
                .onAppear { appDelegate.model = model }
        }
        .defaultSize(width: 680, height: 500)
        .commands { AppCommands(model: model) }

        Window("Reports", id: WindowID.reports) {
            ReportsView()
                .environment(model)
        }
        .defaultSize(width: 780, height: 640)

        Window("Sync to Jira", id: WindowID.jira) {
            JiraSyncView()
                .environment(model)
        }
        .defaultSize(width: 820, height: 560)

        Settings {
            PreferencesView()
                .environment(model)
        }

        MenuBarExtra(isInserted: menuBarBinding) {
            MenuBarContent()
                .environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
    }

    private var menuBarBinding: Binding<Bool> {
        Binding(get: { model.prefs.showMenuBarItem }, set: { model.prefs.showMenuBarItem = $0 })
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    /// Keep running (timer, reminders, menu bar item) when the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    #if DEBUG
    /// Development aid: `MACTIMELOG_SNAPSHOT_DIR=/some/dir` saves PNGs of the app's windows
    /// a few seconds after launch (no Screen Recording permission needed).
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let dir = ProcessInfo.processInfo.environment["MACTIMELOG_SNAPSHOT_DIR"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                let model = AppModel.shared
                model.open(window: WindowID.reports)
                model.open(window: WindowID.jira)
                // MACTIMELOG_SNAPSHOT_JIRA_DRY_RUN=1 also runs a gtimelog2jira preview (never a real sync).
                if ProcessInfo.processInfo.environment["MACTIMELOG_SNAPSHOT_JIRA_DRY_RUN"] == "1" {
                    let range = model.jira.period.range(
                        workDayStart: model.session.dayStart, boundary: model.prefs.dayBoundary,
                        customFrom: model.jira.customFrom, customTo: model.jira.customTo)
                    model.jira.run(dryRun: true, prefs: model.prefs, since: range.from, until: range.to)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            for window in NSApp.windows where window.isVisible {
                guard let view = window.contentView?.superview ?? window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let name = window.title.isEmpty ? "window-\(window.windowNumber)" : window.title
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            }
        }
    }
    #endif

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            MainActor.assumeIsolated { model?.showMainWindow() }
        }
        return true
    }
}

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandMenu("Log") {
            WindowButton(title: "Reports", id: WindowID.reports)
                .keyboardShortcut("r")
            WindowButton(title: "Sync to Jira…", id: WindowID.jira)
                .keyboardShortcut("j")
            Divider()
            Button("Open Log File") { model.openLogFile() }
                .keyboardShortcut("l")
            Button("Reload Log File") { model.reloadFromDisk() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Show Data Folder in Finder") { model.revealDataFolder() }
        }
        CommandGroup(replacing: .help) {
            Button("How MacTimeLog Works") { showHelp() }
        }
    }

    private func showHelp() {
        let alert = NSAlert()
        alert.messageText = "How MacTimeLog works"
        alert.informativeText = """
        1. Press Start when you begin your working day.
        2. Each time you finish an activity, type what you did and press Return. \
        The time since the previous entry is attributed to it.
        3. Pick a project for work activities with the popup next to the input.

        • End an entry with ** to log it as slacking (e.g. "lunch **").
        • Use *** to log time that should not be counted at all.

        Everything is stored in a plain text log you can open and edit (⌘L). \
        Reports (⌘R) summarise any period and can be exported as text.
        """
        alert.runModal()
    }
}

private struct WindowButton: View {
    @Environment(\.openWindow) private var openWindow
    let title: String
    let id: String

    var body: some View {
        Button(title) { openWindow(id: id) }
    }
}

// MARK: - Menu bar

private struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        let totals = model.totals
        Text("\(Image(systemName: "timer")) \(DurationFormat.clock(totals.work))")
            .monospacedDigit()
    }
}

private struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let totals = model.totals
        Text("Spent \(DurationFormat.clock(totals.work)) · Left \(DurationFormat.clock(totals.left))")
        Text("Current activity \(DurationFormat.clock(totals.current))")
        Divider()
        Button("Show MacTimeLog") {
            model.openWindowHandler = { id in openWindow(id: id) }
            model.showMainWindow()
        }
        Button("Reports") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: WindowID.reports)
        }
        Divider()
        Button("Quit MacTimeLog") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
