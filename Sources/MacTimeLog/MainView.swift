import SwiftUI
import MacTimeLogCore

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            CountersBar()
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            Divider()
            SessionList()
            Divider()
            InputBar()
                .padding(12)
        }
        .frame(minWidth: 560, minHeight: 360)
        .onAppear {
            model.openWindowHandler = { id in openWindow(id: id) }
        }
        .alert("MacTimeLog", isPresented: errorBinding) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}

// MARK: - Counters

struct CountersBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let totals = model.totals
        HStack(spacing: 10) {
            CounterTile(title: "Spent", value: DurationFormat.clock(totals.work), tint: .green)
            CounterTile(title: "Slacking", value: DurationFormat.clock(totals.slack), tint: .gray)
            CounterTile(title: "Left", value: DurationFormat.clock(totals.left), tint: .orange)
            CounterTile(title: "Current", value: DurationFormat.clock(totals.current), tint: totals.pendingKind.tint)
                .help("Time since the last entry. It counts as \(totals.pendingKind.label.lowercased()) based on what you've typed.")
            if model.prefs.showWorkTill {
                CounterTile(title: "Work till", value: totals.workTill.formatted(date: .omitted, time: .shortened), tint: .blue)
            }
        }
    }
}

private struct CounterTile: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5).fill(tint).frame(width: 3).padding(.vertical, 8)
        }
    }
}

extension TaskKind {
    var tint: Color {
        switch self {
        case .work: .green
        case .slack: .gray
        case .ignored: .secondary
        }
    }

    var label: String {
        switch self {
        case .work: "Work"
        case .slack: "Slacking"
        case .ignored: "Not counted"
        }
    }
}

// MARK: - Today's entries

struct SessionList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let rows = model.session.rows
        Group {
            if rows.isEmpty {
                ContentUnavailableView {
                    Label("Your working day hasn't started", systemImage: "sunrise")
                } description: {
                    Text("Press **Start** when you begin working. Then, whenever you finish an activity, type what you did and press Return.")
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows) { row in
                                SessionRowView(row: row)
                                    .id(row.id)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 5)
                                    .background(row.id % 2 == 1 ? Color.primary.opacity(0.03) : .clear)
                            }
                        }
                        .padding(.vertical, 6)
                        .textSelection(.enabled)
                    }
                    .onAppear { proxy.scrollTo(rows.last?.id, anchor: .bottom) }
                    .onChange(of: rows.count) {
                        withAnimation { proxy.scrollTo(rows.last?.id, anchor: .bottom) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct SessionRowView: View {
    @Environment(AppModel.self) private var model
    let row: DaySession.Row

    var body: some View {
        let entry = row.entry
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if entry.isDayStart {
                Image(systemName: "sunrise.fill")
                    .foregroundStyle(.orange)
                    .frame(width: 48, alignment: .trailing)
                Text("Working day started at \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                    .foregroundStyle(.secondary)
            } else {
                Text(row.duration.map(DurationFormat.clock) ?? "–")
                    .monospacedDigit()
                    .fontWeight(.medium)
                    .frame(width: 48, alignment: .trailing)
                if model.prefs.showEntryTime {
                    Text(formattedTime(entry.date))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
                if entry.kind == .work, !entry.project.isEmpty, entry.project != LogEntry.defaultProject {
                    Text(entry.project)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
                Text(entry.task)
                    .foregroundStyle(style(for: entry.kind))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func style(for kind: TaskKind) -> HierarchicalShapeStyle {
        switch kind {
        case .work: .primary
        case .slack: .secondary
        case .ignored: .tertiary
        }
    }

    private func formattedTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = model.prefs.entryTimeFormat
        return formatter.string(from: date)
    }
}

// MARK: - Input

struct InputBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let started = model.session.isStarted
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("Project", selection: $model.selectedProject) {
                    ForEach(model.projects, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 150)
                .help("Project for work activities")

                TaskInputField(
                    text: $model.input,
                    suggestions: model.suggestions,
                    placeholder: started ? "What did you just finish?" : "Press Start to begin your working day",
                    focusRequest: model.focusRequest,
                    onSubmit: model.submit
                )
                .frame(minWidth: 200)

                Button(started ? "Done" : "Start") { model.submit() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .help(started ? "Log the activity (Return)" : "Start your working day")
            }
            HintLine()
        }
    }
}

private struct HintLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let text = model.input.trimmingCharacters(in: .whitespaces)
        let kind = TaskKind(task: model.input)
        Group {
            if !model.session.isStarted {
                Text("Tip: end an activity with ** to log it as slacking, *** to not count it.")
            } else if text.isEmpty {
                Text("Type the activity you just finished and press Return. Add ** for slacking, *** to not count it.")
            } else {
                HStack(spacing: 4) {
                    Circle().fill(kind.tint).frame(width: 7, height: 7)
                    switch kind {
                    case .work: Text("Will be logged as work in **\(model.selectedProject)**")
                    case .slack: Text("Will be logged as slacking")
                    case .ignored: Text("Will be logged but not counted")
                    }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.leading, 158)
    }
}
