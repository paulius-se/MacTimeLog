import AppKit
import SwiftUI
import MacTimeLogCore

/// "Sync to Jira" window: runs gtimelog2jira for a period, with a dry-run preview first.
struct JiraSyncView: View {
    @Environment(AppModel.self) private var model

    private var jira: JiraSyncController { model.jira }

    var body: some View {
        @Bindable var jira = model.jira
        let range = currentRange
        let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: range.until) ?? range.until

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Period", selection: $jira.period) {
                    ForEach(ReportPeriod.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                DatePicker("From", selection: $jira.customFrom, displayedComponents: .date)
                    .disabled(jira.period != .custom)
                    .fixedSize()
                DatePicker("To", selection: $jira.customTo, displayedComponents: .date)
                    .disabled(jira.period != .custom)
                    .fixedSize()
                Spacer()
            }
            .disabled(jira.isRunning)
            .padding(14)

            Divider()
            statusBar
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            Divider()
            outputView
            Divider()

            HStack(spacing: 10) {
                Toggle("Verbose", isOn: Bindable(model.prefs).jiraVerbose)
                    .disabled(jira.isRunning)
                    .help("Also list entries that already exist in Jira (-v)")
                Spacer()
                if jira.isRunning {
                    ProgressView().controlSize(.small)
                    Button("Stop") { jira.stop() }
                } else {
                    Button("Clear") { jira.clear() }
                        .disabled(jira.output.isEmpty && jira.setupError == nil)
                }
                Button("Preview (Dry Run)") {
                    jira.run(dryRun: true, prefs: model.prefs, since: range.since, until: range.until)
                }
                .disabled(jira.isRunning)
                .keyboardShortcut("p")
                Button("Sync to Jira…") { confirmSync(since: range.since, lastDay: lastDay, until: range.until) }
                    .buttonStyle(.borderedProminent)
                    .disabled(jira.isRunning)
            }
            .padding(12)
        }
        .frame(minWidth: 700, minHeight: 460)
        .onAppear { syncCustomDates() }
        .onChange(of: jira.period) { syncCustomDates() }
        .sheet(isPresented: $jira.isAskingForPassword) {
            PasswordSheet()
                .environment(model)
        }
    }

    // MARK: - Parts

    @ViewBuilder
    private var statusBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let error = jira.setupError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(error)
                    SettingsLink { Text("Check paths in Settings › Jira") }
                        .buttonStyle(.link)
                }
            } else if jira.isRunning {
                Text(jira.runningDryRun ? "Previewing…" : "Syncing to Jira…")
            } else if let summary = jira.summary {
                summaryText(summary)
            } else {
                Text("Runs **gtimelog2jira** on your MacTimeLog log. Preview first: a dry run shows what would be added without changing anything in Jira.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .font(.callout)
    }

    @ViewBuilder
    private func summaryText(_ summary: JiraSyncSummary) -> some View {
        if let failure = summary.failure {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            Text(failure)
        } else {
            Image(systemName: summary.errors > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(summary.errors > 0 ? .orange : .green)
            let what = jira.lastRunWasDryRun
                ? "Preview: \(summary.added) work \(summary.added == 1 ? "log" : "logs") would be added."
                : "Synced: \(summary.added) work \(summary.added == 1 ? "log" : "logs") added."
            Text(what
                 + (summary.errors > 0 ? " \(summary.errors) failed." : "")
                 + (summary.hasPartialOverlapWarning ? " Some entries overlap existing Jira logs and were skipped." : ""))
        }
    }

    private var outputView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if let commandLine = jira.commandLine {
                        Text("$ " + commandLine)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 6)
                    }
                    let lines = jira.output.components(separatedBy: "\n")
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .foregroundStyle(color(for: line))
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: jira.output) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func color(for line: String) -> Color {
        if line.hasPrefix("ADD:") { return .green }
        if line.hasPrefix("ERR:") || line.hasPrefix("Error:") || line.hasPrefix("Traceback") { return .red }
        if line.hasPrefix("WARNING") || line.hasPrefix("OVR:") { return .orange }
        return .primary
    }

    // MARK: - Range & actions

    /// `since` = first day, `until` = the day after the last day (what the script expects).
    private var currentRange: (since: Date, until: Date) {
        let r = jira.period.range(workDayStart: model.session.dayStart, boundary: model.prefs.dayBoundary,
                                  customFrom: jira.customFrom, customTo: jira.customTo)
        return (r.from, r.to)
    }

    private func syncCustomDates() {
        guard jira.period != .custom else { return }
        let range = currentRange
        jira.customFrom = range.since
        jira.customTo = Calendar.current.date(byAdding: .day, value: -1, to: range.until) ?? range.until
    }

    private func confirmSync(since: Date, lastDay: Date, until: Date) {
        let alert = NSAlert()
        let from = since.formatted(date: .long, time: .omitted)
        let to = lastDay.formatted(date: .long, time: .omitted)
        alert.messageText = "Send work logs to Jira?"
        alert.informativeText = """
        This creates Jira work log entries for \(from == to ? from : "\(from) – \(to)"). \
        Entries that already exist in Jira are skipped.

        Tip: run Preview (Dry Run) first to see exactly what will be added.
        """
        alert.addButton(withTitle: "Sync to Jira")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            jira.run(dryRun: false, prefs: model.prefs, since: since, until: until)
        }
    }
}

private struct PasswordSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var jira = model.jira
        VStack(alignment: .leading, spacing: 12) {
            Text("Jira password").font(.headline)
            Text("gtimelog2jira needs your Jira password or API token. It will save it in your Keychain, so you only need to enter it once.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Password or API token", text: $jira.passwordInput)
                .onSubmit { jira.sendPassword() }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { jira.stop() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { jira.sendPassword() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(jira.passwordInput.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
