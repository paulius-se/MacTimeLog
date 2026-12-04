import SwiftUI
import MacTimeLogCore

struct PreferencesView: View {
    var body: some View {
        TabView {
            GeneralPreferences()
                .tabItem { Label("General", systemImage: "gearshape") }
            ReminderPreferences()
                .tabItem { Label("Reminders", systemImage: "bell") }
            ProjectPreferences()
                .tabItem { Label("Projects", systemImage: "folder") }
            EmailPreferences()
                .tabItem { Label("Email", systemImage: "envelope") }
            JiraPreferences()
                .tabItem { Label("Jira", systemImage: "arrow.up.forward.app") }
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralPreferences: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                Stepper(value: $prefs.workDayHours, in: 0.5...24, step: 0.5) {
                    LabeledContent("Working day length") {
                        Text("\(prefs.workDayHours.formatted(.number.precision(.fractionLength(0...1)))) h")
                            .monospacedDigit()
                    }
                }
                DatePicker("New working day starts at", selection: boundaryBinding, displayedComponents: .hourAndMinute)
                Toggle("Show “Work till” estimate", isOn: $prefs.showWorkTill)
            } footer: {
                Text("Entries made before this time count towards the previous working day.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show time of each entry in the list", isOn: $prefs.showEntryTime)
                TextField("Time format", text: $prefs.entryTimeFormat)
                    .disabled(!prefs.showEntryTime)
                Toggle("Show help when starting the day", isOn: $prefs.showHelpOnStart)
                Toggle("Show timer in the menu bar", isOn: $prefs.showMenuBarItem)
            } footer: {
                Text("Time format uses Unicode patterns, e.g. `'at' HH:mm` or `HH:mm`.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Data") {
                LabeledContent("Log file") {
                    Text(AppPaths.logFile.path(percentEncoded: false))
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                HStack {
                    Button("Open Log") { model.openLogFile() }
                    Button("Show in Finder") { model.revealDataFolder() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var boundaryBinding: Binding<Date> {
        Binding(
            get: { model.prefs.dayBoundary.start(ofDay: Date()) },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                model.prefs.dayBoundary = DayBoundary(hour: c.hour ?? 6, minute: c.minute ?? 0)
            }
        )
    }
}

private struct ReminderPreferences: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                Toggle("Remind me to log my activity", isOn: $prefs.remindersEnabled)
                    .onChange(of: prefs.remindersEnabled) { _, enabled in
                        if enabled { model.notifier.requestAuthorization() }
                    }
                Stepper(value: $prefs.reminderAfterMinutes, in: 5...480, step: 5) {
                    LabeledContent("When an activity runs longer than") {
                        Text("\(prefs.reminderAfterMinutes) min").monospacedDigit()
                    }
                }
                .disabled(!prefs.remindersEnabled)
                Stepper(value: $prefs.reminderRepeatMinutes, in: 1...240) {
                    LabeledContent("Repeat every") {
                        Text("\(prefs.reminderRepeatMinutes) min").monospacedDigit()
                    }
                }
                .disabled(!prefs.remindersEnabled)
                Toggle("Play sound", isOn: $prefs.reminderSound)
                    .disabled(!prefs.remindersEnabled)
            } footer: {
                Text("Shows a “What are you working on?” notification. Allow notifications for MacTimeLog in System Settings › Notifications if none appear.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Send Test Notification") { model.sendTestReminder() }
            }
        }
        .formStyle(.grouped)
    }
}

private final class ProjectForm: ObservableObject {
    @Published var newName = ""
    @Published var selection: String?
    @Published var error: String?
}

private struct ProjectPreferences: View {
    @Environment(AppModel.self) private var model
    @StateObject private var form = ProjectForm()

    var body: some View {
        Form {
            Section {
                List(selection: $form.selection) {
                    ForEach(model.projects, id: \.self) { project in
                        Text(project).tag(project)
                    }
                }
                .frame(height: 180)
                HStack {
                    Button("Remove", role: .destructive) {
                        if let selection = form.selection { model.removeProject(selection) }
                        form.selection = nil
                    }
                    .disabled(form.selection == nil || model.projects.count < 2)
                    Spacer()
                }
            } footer: {
                Text("Removing a project keeps its entries in the log.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Add Project") {
                HStack {
                    TextField("Project name", text: $form.newName)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(form.newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let error = form.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        do {
            try model.addProject(form.newName)
            form.newName = ""
            form.error = nil
        } catch {
            form.error = error.localizedDescription
        }
    }
}

private struct JiraPreferences: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                PathRow(title: "Python", path: $prefs.jiraPythonPath, mustBeExecutable: true,
                        defaultPath: Preferences.defaultJiraPython)
                PathRow(title: "Script", path: $prefs.jiraScriptPath,
                        defaultPath: Preferences.defaultJiraScript)
                PathRow(title: "Config", path: $prefs.jiraConfigPath,
                        defaultPath: Preferences.defaultJiraConfig,
                        relativeTo: (prefs.jiraScriptPath as NSString).expandingTildeInPath)
            } header: {
                Text("gtimelog2jira")
            } footer: {
                Text("""
                MacTimeLog runs `python gtimelog2jira.py -c <config> --since … --until …` from the script's folder. \
                The config's `timelog` setting must point to \(AppPaths.logFile.path(percentEncoded: false)). \
                If the Jira password isn't in your Keychain yet, you'll be asked for it.
                """)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Toggle("Verbose output (-v)", isOn: $prefs.jiraVerbose)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PathRow: View {
    let title: String
    @Binding var path: String
    var mustBeExecutable = false
    var defaultPath: String
    /// Script path; a relative config path is resolved against its folder.
    var relativeTo: String?

    var body: some View {
        HStack {
            Image(systemName: isValid ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(isValid ? .green : .red)
                .help(isValid ? "Found" : "Not found")
            TextField(title, text: $path, prompt: Text(defaultPath))
                .truncationMode(.head)
            Button("Choose…", action: choose)
        }
    }

    private var resolved: String {
        let expanded = (path as NSString).expandingTildeInPath
        if !expanded.hasPrefix("/"), let relativeTo {
            return URL(fileURLWithPath: relativeTo).deletingLastPathComponent()
                .appendingPathComponent(expanded).standardizedFileURL.path
        }
        return expanded
    }

    private var isValid: Bool {
        mustBeExecutable ? FileManager.default.isExecutableFile(atPath: resolved)
                         : FileManager.default.fileExists(atPath: resolved)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        let current = URL(fileURLWithPath: resolved)
        panel.directoryURL = current.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            let home = NSHomeDirectory()
            path = url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
        }
    }
}

private struct EmailPreferences: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                TextField("To", text: $prefs.emailRecipients, prompt: Text(ReportEmail.defaultRecipients))
                TextField("From account", text: $prefs.emailSender, prompt: Text(ReportEmail.defaultSender))
                TextField("Subject", text: $prefs.emailSubjectTemplate, prompt: Text(ReportEmail.defaultSubjectTemplate))
                LabeledContent("Last month’s subject") {
                    Text(previewSubject).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } header: {
                Text("Report email")
            } footer: {
                Text("""
                Reports › Email… opens a draft in Mail for you to review and send. \
                Separate several recipients with commas. “From account” must match one of your Mail accounts. \
                Subject placeholders: {year} and {month} (from the report period), {from} and {to} (first and last day).
                """)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Text("""
                To keep the columns aligned, MacTimeLog switches the draft to plain text (Format › Make Plain Text) \
                and pastes the report into it. This needs MacTimeLog enabled in System Settings › Privacy & Security › \
                Accessibility. Without it, the report is left on the clipboard: press ⇧⌘T in the draft, click into \
                the body and press ⌘V.
                """)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Plain text")
            }
        }
        .formStyle(.grouped)
    }

    private var previewSubject: String {
        let range = ReportPeriod.previousMonth.range(
            workDayStart: model.session.dayStart, boundary: model.prefs.dayBoundary,
            customFrom: Date(), customTo: Date())
        return ReportEmail.subject(template: model.prefs.emailSubjectTemplate, from: range.from, to: range.to)
    }
}
