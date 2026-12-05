import DesignSystem
import Maintenance
public import SwiftUI

/// Optimize: a check of the whole Mac, then only the fixes worth running, with every task one click away.
public struct OptimizeView: View {
    let model: OptimizeModel

    public init(model: OptimizeModel) { self.model = model }

    public var body: some View {
        Group {
            if model.showsAll && ![.notStarted, .checking, .running].contains(model.phase) {
                AllTasksView(model: model)
            } else {
                switch model.phase {
                case .notStarted:
                    StartScreen(
                        "Keep your Mac running well", line: "Checks caches, indexes and logs, and says what needs fixing.",
                        button: "Check Your Mac"
                    ) { Task { await model.checkAll() } }
                case .checking: checking
                case .recommended: recommended
                case .healthy: healthy
                case .running: running
                case .done(let results): OptimizeDoneView(results: results) { Task { await model.finish() } }
                }
            }
        }
    }

    private var checking: some View {
        VStack(spacing: 0) {
            Text("Checking your Mac").font(.system(size: 26, weight: .bold))
            ProgressLine(
                fraction: Double(model.checked) / Double(model.tasks.count), colors: [.primary.opacity(0.9), .primary.opacity(0.7)]
            )
            .frame(width: 300)
            .padding(.top, 20)
            Text(model.checking?.checking ?? "Finishing")
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.7))
                .lineLimit(1)
                .padding(.top, 14)
            Text("\(model.checked) of \(model.tasks.count) checks")
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.7))
                .monospacedDigit()
                .padding(.top, 4)
            Button("Stop") { model.stopChecking() }
                .secondaryActionStyle()
                .keyboardShortcut(.cancelAction)
                .padding(.top, 30)
        }
        .centered()
    }

    private var recommended: some View {
        let tasks = model.recommended
        return VStack(spacing: 0) {
            Text("\(tasks.count) \(tasks.count == 1 ? "fix" : "fixes") worth running").font(.system(size: 30, weight: .bold))
            Text("Everything else looks normal on this Mac.")
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                    TaskRow(model: model, task: task).padding(.horizontal, 16).rowDivider(index > 0)
                }
            }
            .padding(.vertical, 4)
            .frame(width: 520)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.07)))
            .padding(.top, 24)
            let count = model.chosen.count
            Button(count == 0 ? "Run Fixes" : "Run \(count) \(count == 1 ? "Fix" : "Fixes")") { Task { await model.runSelected() } }
                .primaryActionStyle()
                .keyboardShortcut(.defaultAction)
                .disabled(count == 0)
                .padding(.top, 24)
            showAll.padding(.top, 14)
        }
        .centered()
    }

    private var healthy: some View {
        VStack(spacing: 0) {
            SymbolTile("checkmark", color: Palette.safe, size: 64)
            Text("Your Mac looks healthy").font(.system(size: 26, weight: .bold)).padding(.top, 18)
            Text("None of the \(model.tasks.count) checks found anything to fix.")
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.top, 8)
            showAll.padding(.top, 16)
        }
        .centered()
    }

    private var running: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Running \(model.chosen.count) \(model.chosen.count == 1 ? "task" : "tasks")").font(.system(size: 17, weight: .semibold))
        }
        .centered()
    }

    private var showAll: some View {
        Button("Show all \(model.tasks.count) tasks") { model.showsAll = true }.buttonStyle(.link).font(
            .system(size: 13, weight: .semibold))
    }
}

/// Every task in two columns by group, each with its checkbox and what its check found.
private struct AllTasksView: View {
    let model: OptimizeModel

    var body: some View {
        let chosen = model.chosen
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Button {
                    model.showsAll = false
                } label: {
                    Label(model.phase == .healthy ? "Back" : "Recommended", systemImage: "chevron.left")
                }
                .buttonStyle(.link)
                .font(.system(size: 13))
                Text("All tasks").font(.system(size: 22, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            ScrollView {
                HStack(alignment: .top, spacing: 28) {
                    column([.maintenance, .databases, .dockFontsNetwork])
                    column([.launchSpeed, .searchAndPreviews, .developerTools, .aiTools])
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            BottomBar {
                VStack(alignment: .leading, spacing: 3) {
                    Text(chosen.isEmpty ? "No tasks selected" : "\(chosen.count) \(chosen.count == 1 ? "task" : "tasks") selected")
                        .fontWeight(.semibold)
                    let admin = chosen.filter(\.needsAdmin).count
                    if admin > 0 {
                        Text("\(admin) \(admin == 1 ? "needs" : "need") your password, asked once")
                            .font(.system(size: 11))
                            .foregroundStyle(.primary.opacity(0.7))
                    }
                }
            } trailing: {
                Button(chosen.isEmpty ? "Run Tasks" : "Run \(chosen.count) \(chosen.count == 1 ? "Task" : "Tasks")") {
                    Task { await model.runSelected() }
                }
                .primaryActionStyle()
                .disabled(chosen.isEmpty)
            }
        }
    }

    private func column(_ groups: [MaintenanceTask.Group]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(groups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title).font(.system(size: 13, weight: .semibold)).padding(.bottom, 4)
                    ForEach(Array(model.tasks.filter { $0.group == group }.enumerated()), id: \.element.id) { index, task in
                        TaskRow(model: model, task: task).rowDivider(index > 0)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One task: checkbox, what it does, when it helps, and what its check found.
private struct TaskRow: View {
    let model: OptimizeModel
    let task: MaintenanceTask

    var body: some View {
        @Bindable var model = self.model
        let check = model.checks[task.id]
        HStack(spacing: 12) {
            Toggle(
                isOn: Binding(
                    get: { model.selected.contains(task.id) },
                    set: { on in
                        if on { model.selected.insert(task.id) } else { model.selected.remove(task.id) }
                    })
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title).font(.system(size: 13, weight: .semibold))
                    Text(task.detail).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.boardCheckbox)
            .disabled(check?.canRun != true)
            if let status = check?.status {
                Text(status.text)
                    .font(.system(size: 11, weight: status.found ? .semibold : .regular))
                    .foregroundStyle(status.found ? AnyShapeStyle(Palette.warning) : AnyShapeStyle(.primary.opacity(0.7)))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .contextMenu {
            if model.neverRun.contains(task.id) {
                Button("Allow This Task Again") { model.setNeverRun(task.id, false) }
            } else {
                Button("Never Run This") { model.setNeverRun(task.id, true) }
            }
        }
    }
}

/// After running: each task with whether it finished and what it did.
private struct OptimizeDoneView: View {
    let results: [MaintenanceResult]
    let done: () -> Void

    var body: some View {
        let finished = results.filter(\.succeeded).count
        VStack(spacing: 0) {
            ZStack {
                Circle().fill((finished == results.count ? Palette.safe : Palette.warning).gradient)
                Image(systemName: finished == results.count ? "checkmark" : "exclamationmark").font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            Text(title(finished: finished)).font(.system(size: 26, weight: .bold)).padding(.top, 18)
            VStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.taskID) { index, result in
                    HStack(spacing: 12) {
                        // White on green, as on the board; the circle's colour says how it went.
                        Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 20))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, result.succeeded ? Palette.safe : Palette.warning)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(MaintenanceTask.all.first { $0.id == result.taskID }?.title ?? result.taskID)
                                .font(.system(size: 13, weight: .semibold))
                            Text(result.message ?? (result.succeeded ? "Done" : "Did not finish"))
                                .font(.system(size: 11))
                                .foregroundStyle(.primary.opacity(0.7))
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .rowDivider(index > 0)
                }
            }
            .padding(.vertical, 4)
            .frame(width: 440)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.07)))
            .padding(.top, 22)
            Button("Done", action: done).primaryActionStyle().keyboardShortcut(.defaultAction).padding(.top, 24)
        }
        .centered()
    }

    private func title(finished: Int) -> String {
        let noun = results.count == 1 ? "fix" : "fixes"
        return finished == results.count ? "\(results.count) \(noun) done" : "\(finished) of \(results.count) \(noun) done"
    }
}

extension TaskCheck {
    /// The words beside a task: what it found, what it would do, or why it is not needed.
    var status: (text: String, found: Bool)? {
        switch self {
        case .found(let text): (text, true)
        case .ready(let note): note.map { ($0, false) }
        case .skip(let reason): (reason, false)
        }
    }
}

extension View {
    fileprivate func centered() -> some View {
        centeredInTab()
    }
}
