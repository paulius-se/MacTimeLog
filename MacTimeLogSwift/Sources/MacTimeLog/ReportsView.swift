import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MacTimeLogCore

struct ReportsView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case tasks = "Tasks", projects = "Projects", slacking = "Slacking"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage("reports.period") private var period: ReportPeriod = .today
    @AppStorage("reports.kind") private var kind: Kind = .tasks
    private var customFrom: Date {
        get { model.reportCustomFrom }
        nonmutating set { model.reportCustomFrom = newValue }
    }
    private var customTo: Date {
        get { model.reportCustomTo }
        nonmutating set { model.reportCustomTo = newValue }
    }

    var body: some View {
        let range = currentRange
        let stats = Statistics(entries: model.entries, from: range.from, to: range.to)

        VStack(spacing: 0) {
            controls
                .padding(14)
            Divider()
            SummaryBar(stats: stats)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            Divider()
            chart(for: stats)
            Divider()
            HStack {
                Text(rangeDescription(stats))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Sync to Jira…") { openJiraSync() }
                    .help("Send this period's work logs to Jira with gtimelog2jira")
                Button("Email…") { email(stats) }
                    .help("Create a Mail draft with this report (Settings › Email)")
                Button("Copy as Text") { copy(stats) }
                Button("Export…") { export(stats) }
                    .keyboardShortcut("e")
            }
            .padding(12)
        }
        .frame(minWidth: 620, minHeight: 460)
        .onAppear { syncCustomDates() }
        .onChange(of: period) { syncCustomDates() }
    }

    private var controls: some View {
        @Bindable var model = model
        return HStack(spacing: 12) {
            Picker("Period", selection: $period) {
                ForEach(ReportPeriod.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()

            DatePicker("From", selection: $model.reportCustomFrom, displayedComponents: .date)
                .disabled(period != .custom)
                .fixedSize()
            DatePicker("To", selection: $model.reportCustomTo, displayedComponents: .date)
                .disabled(period != .custom)
                .fixedSize()

            Spacer()

            Picker("Show", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    @ViewBuilder
    private func chart(for stats: Statistics) -> some View {
        let isEmpty: Bool = switch kind {
        case .tasks, .projects: stats.projects.isEmpty
        case .slacking: stats.slacking.isEmpty
        }
        if isEmpty {
            ContentUnavailableView("Nothing logged", systemImage: "chart.bar.xaxis",
                                   description: Text("No \(kind == .slacking ? "slacking" : "work") was logged in this period."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    switch kind {
                    case .tasks:
                        let maxValue = stats.projects.flatMap(\.tasks).map(\.seconds).max() ?? 1
                        ForEach(stats.projects) { project in
                            HStack(alignment: .firstTextBaseline) {
                                Text(project.name).font(.headline)
                                Spacer()
                                Text(DurationFormat.clock(project.total))
                                    .font(.headline).monospacedDigit()
                            }
                            .padding(.top, 6)
                            ForEach(project.tasks) { line in
                                BarRow(line: line, maxValue: maxValue, tint: .green)
                            }
                        }
                    case .projects:
                        let lines = stats.projectLines
                        let maxValue = lines.map(\.seconds).max() ?? 1
                        ForEach(lines) { BarRow(line: $0, maxValue: maxValue, tint: .orange) }
                    case .slacking:
                        let maxValue = stats.slacking.map(\.seconds).max() ?? 1
                        ForEach(stats.slacking) { BarRow(line: $0, maxValue: maxValue, tint: .gray) }
                    }
                }
                .padding(14)
                .textSelection(.enabled)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    // MARK: - Range

    private var currentRange: (from: Date, to: Date) {
        period.range(workDayStart: model.session.dayStart, boundary: model.prefs.dayBoundary,
                     customFrom: customFrom, customTo: customTo)
    }

    /// Show the dates of the selected period in the (disabled) custom pickers,
    /// so switching to Custom starts from them.
    private func syncCustomDates() {
        guard period != .custom else { return }
        let range = currentRange
        customFrom = range.from
        customTo = Calendar.current.date(byAdding: .day, value: -1, to: range.to) ?? range.to
    }

    private func rangeDescription(_ stats: Statistics) -> String {
        let from = stats.from.formatted(date: .abbreviated, time: .shortened)
        let to = stats.to.formatted(date: .abbreviated, time: .shortened)
        return "\(from) – \(to) · \(stats.days) \(stats.days == 1 ? "day" : "days")"
    }

    private func openJiraSync() {
        let jira = model.jira
        if !jira.isRunning {
            jira.customFrom = customFrom
            jira.customTo = customTo
            jira.period = period
        }
        openWindow(id: WindowID.jira)
    }

    // MARK: - Export

    private func email(_ stats: Statistics) {
        let prefs = model.prefs
        let recipients = ReportEmail.addresses(prefs.emailRecipients)
        guard !recipients.isEmpty else {
            model.errorMessage = "Set the report recipient in Settings › Email first."
            return
        }
        do {
            let plainText = try MailDraft.create(
                subject: ReportEmail.subject(template: prefs.emailSubjectTemplate, from: stats.from, to: stats.to),
                body: ReportText.make(stats),
                recipients: recipients,
                sender: prefs.emailSender.trimmingCharacters(in: .whitespaces))
            showPlainTextFallback(for: plainText)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't create the email"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    /// The draft exists either way; if it couldn't be switched to plain text, say why and how to fix it.
    private func showPlainTextFallback(for result: MailDraft.PlainTextResult) {
        let reason: String
        switch result {
        case .converted, .alreadyPlain:
            return
        case .noAccessibilityPermission:
            reason = "MacTimeLog doesn't have Accessibility permission, which it needs to choose Format › Make Plain Text in Mail."
        case .failed(let detail):
            reason = "Switching the draft to plain text failed (\(detail))."
        }
        let alert = NSAlert()
        alert.messageText = "Draft created — make it plain text before sending"
        alert.informativeText = """
        \(reason)

        In the Mail draft, press ⇧⌘T (Format › Make Plain Text) so the report columns stay aligned.

        To let MacTimeLog do this automatically, enable MacTimeLog in System Settings › Privacy & Security › \
        Accessibility. After a rebuild of the app you may need to remove and re-add it there.
        """
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Accessibility Settings")
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            MailDraft.openAccessibilitySettings()
        } else if let mail = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").first {
            mail.activate()
        }
    }

    private func copy(_ stats: Statistics) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ReportText.make(stats), forType: .string)
    }

    private func export(_ stats: Statistics) {
        let text = ReportText.make(stats)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = ReportText.suggestedFileName(stats)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                model.errorMessage = "Couldn't save the report: \(error.localizedDescription)"
            }
        }
    }
}

private struct SummaryBar: View {
    let stats: Statistics

    var body: some View {
        HStack(spacing: 24) {
            metric("Work done", stats.totalWork)
            metric("Work per day", stats.averageWork)
            metric("Slacking", stats.totalSlack)
            metric("Slacking per day", stats.averageSlack)
            Spacer()
        }
    }

    private func metric(_ title: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(DurationFormat.clock(seconds))
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
        }
    }
}

private struct BarRow: View {
    let line: ReportLine
    let maxValue: TimeInterval
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(line.title)
                .lineLimit(2)
                .help(line.title)
            HStack(spacing: 8) {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(tint.gradient)
                        .frame(width: max(3, geo.size.width * CGFloat(line.seconds / max(maxValue, 1))))
                }
                .frame(height: 10)
                Text(DurationFormat.clock(line.seconds))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }
}
