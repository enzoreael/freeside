import SwiftUI

/// Everything a progress sheet says and shows.
struct RunPlan {
    struct Step {
        let title: String
        /// A Solar icon, or the picture of an app when every step is an app.
        var icon = "check"
        var app: (art: String?, name: String)?
        /// The bundle ID, when the step is an app.
        var detail: String?
    }

    var art: String?
    /// The app this is about. Without one it is about the iPhone. When the steps are apps, the current one shows.
    var app: String?
    /// What the log calls it, such as "verify".
    var command: String
    var steps: [Step]
    /// The last step. It is checked off when everything before it worked. The log says it too.
    var finish = String(localized: "Done")
    /// The step that breaks when an error is being shown.
    var weakStep: Int
    var running: String
    /// Under the title while it runs, such as the version.
    var line: String?
    /// Under that, the bundle ID.
    var detail: String?
    /// What to keep in mind, below the button while it runs.
    var hint: String?
    var done: String
    var doneLine: String
    /// The title when it failed. What went wrong stands under it and comes from `Problem`.
    var failed: String
    /// What goes on by itself after this, such as "Dune installs now". Then there is no button to tap at the end.
    var next: String?
    /// The main button once it worked. "Done" stands under it when it says something else.
    var button = String(localized: "Done")
    /// Called when the main button is tapped in the done state.
    var onButton: (() -> Void)?
    /// Real work for the sheet. `progress` moves the visible step.
    var operation: (@MainActor (@escaping @MainActor (Int) -> Void) async throws -> Void)?
    /// Apple ID profile work: each step is announced when it starts.
    var work: ((_ step: @escaping @MainActor @Sendable (Int) async -> Void) async throws -> Void)?
}

/// The outline closes around the picture while the steps are checked off one by one. Then it worked, or how to fix it.
/// Engine errors are mapped to `Problem`; their technical text stays in the log.
struct RunView: View {
    /// `next` comes a moment after `done`, when something else goes on by itself.
    enum Event { case began, done, next, failed, restarting, stopped }
    private enum Phase { case running, done, failed }

    let plan: RunPlan
    /// Leads to what fixes a problem. Without it a failed sheet only offers to try again.
    var fix: ((Problem.Fix) -> Void)?
    let on: (Event) -> Void

    @Environment(Device.self) private var device
    @Environment(LogStore.self) private var log
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.running
    @State private var problem = Problem.unknown
    @State private var failureTitle: String?
    @State private var failureLine: String?
    @State private var hasCopied = false
    @State private var popup: Popup?
    @State private var step = 0
    @State private var attempt = 0
    @State private var pace = Pace()
    /// How high each step is. With large text some need two lines.
    @State private var heights: [Int: CGFloat] = [:]

    var body: some View {
        VStack(spacing: 24) {
            RunHeader(
                title: title, line: line,
                // When it failed the reason is what counts.
                detail: phase == .failed ? nil : current?.detail ?? plan.detail
            ) {
                if let app { RunEmblem(art: app.art, name: app.name, pace: pace, state: state) }
            }
            VStack(spacing: 0) {
                ForEach(visible, id: \.self) { row($0, plan.steps[$0]).transition(.opacity) }
                // Apps are steps of their own and need no last one.
                if plan.steps.last?.app == nil { row(plan.steps.count, .init(title: plan.finish, icon: "verified")) }
                if visible.count < plan.steps.count {
                    Text("\(min(step + 1, plan.steps.count)) of \(plan.steps.count)").font(.footnote).foregroundStyle(Palette.quiet)
                        .monospacedDigit().padding(.vertical, 6)
                }
            }
            .background(alignment: .top) { marker }
            .padding(.vertical, 6)
            .pane(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            buttons
        }
        // About the iPhone itself: the progress wraps around the whole sheet.
        .preference(key: SheetLine.Key.self, value: app == nil ? SheetLine(pace: pace, state: state) : nil)
        .sensoryFeedback(trigger: phase) { _, new in new == .done ? .success : new == .failed ? .error : nil }
        .task(id: attempt, run)
        // Cancel stops it. A swipe by accident does not.
        .interactiveDismissDisabled(phase == .running || (phase == .done && plan.next != nil))
        .onDisappear { if phase == .running { on(.stopped) } }
    }

    private var current: RunPlan.Step? { plan.steps.indices.contains(step) ? plan.steps[step] : plan.steps.last }

    private var app: (art: String?, name: String)? {
        if let name = plan.app { return (plan.art, name) }
        return current?.app
    }

    private var state: RunEmblem.State {
        switch phase {
        case .running: .running
        case .done: .done
        case .failed: .failed
        }
    }

    /// One shape for all steps. It never goes away and comes back, it only travels.
    private var marker: some View {
        let color = switch phase {
        case .running: Palette.steel.opacity(0.22)
        case .done: Palette.good.opacity(0.14)
        case .failed: Palette.fail.opacity(0.16)
        }
        // Apps have no last step, so it stays on the last app.
        let last = plan.steps.last?.app == nil ? plan.steps.count : plan.steps.count - 1
        let place = min(step, max(last, 0))
        let above = (visible.lowerBound..<max(place, visible.lowerBound)).reduce(CGFloat.zero) { $0 + (heights[$1] ?? 44) }
        return RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(color)
            .frame(height: heights[place] ?? 44)
            .padding(.horizontal, 6)
            .offset(y: above)
            .animation(.smooth(duration: 0.55), value: step)
            .animation(.smooth(duration: 0.55), value: phase)
            .accessibilityHidden(true)
    }

    /// Up to five steps are all there. With more, such as many updates, the list follows the current one.
    private var visible: Range<Int> {
        let count = plan.steps.count
        guard count > 5 else { return 0..<count }
        let first = min(max(step - 1, 0), count - 4)
        return first..<(first + 4)
    }

    private func row(_ index: Int, _ item: RunPlan.Step) -> some View {
        let isDone = index < step || phase == .done
        let isCurrent = index == step
        let color = isCurrent && phase == .failed ? Palette.fail : isCurrent ? Palette.ink : isDone ? Palette.quiet : Palette.faint
        return HStack(spacing: 12) {
            if let app = item.app {
                Artwork(art: app.art, name: app.name, size: 26).opacity(isDone || isCurrent ? 1 : 0.5)
            } else {
                Icon(item.icon, size: 20).foregroundStyle(isCurrent && phase == .running ? Palette.steel : color).frame(width: 26)
            }
            Text(item.title).style(.row, color).frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                if isDone {
                    Icon("check", size: 19).foregroundStyle(Palette.good).transition(.scale(scale: 0.4).combined(with: .opacity))
                } else if isCurrent, phase == .failed {
                    Icon("failed", size: 19).foregroundStyle(Palette.fail)
                } else if isCurrent {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 22, height: 22)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[index] = $0 }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(isDone ? String(localized: "Done")
            : !isCurrent ? String(localized: "Waiting")
            : phase == .failed ? String(localized: "Failed") : String(localized: "Running"))
    }

    private var title: String {
        switch phase {
        case .running: plan.running
        case .done: plan.done
        case .failed: failureTitle ?? plan.failed
        }
    }

    private var line: String? {
        switch phase {
        case .running: plan.line ?? current?.app?.name
        case .done: plan.next ?? plan.doneLine
        case .failed: failureLine ?? problem.text
        }
    }

    @ViewBuilder private var buttons: some View {
        switch phase {
        case .done where plan.next != nil, .running:
            // As high as the buttons at the end, so the sheet does not change its height when it is done.
            VStack(spacing: 4) {
                Pill(title: String(localized: "Cancel"), wide: true) { dismiss() }
                if let hint = plan.hint {
                    // The line under the title says it now. The room stays, so nothing jumps.
                    Text(phase == .done ? " " : hint).font(.footnote).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
            }
        case .done:
            VStack(spacing: 4) {
                Pill(title: plan.button, wide: true, loud: true) {
                    plan.onButton?()
                    dismiss()
                }
                if plan.button != String(localized: "Done") {
                    QuietButton(title: String(localized: "Done")) { dismiss() }
                }
            }
        case .failed:
            VStack(spacing: 8) {
                if problem.fix == .restart {
                    Pill(title: Problem.Fix.restart.title, icon: "refresh", wide: true, loud: true) {
                        popup = .restart {
                            log.add("$ restart", .command)
                            log.add("restarting the iPhone")
                            device.restart()
                            on(.restarting)
                            Task {
                                let ok = await DeviceService.shared.forcePanic()
                                if !ok { log.add("the restart request was refused", .error) }
                            }
                            dismiss()
                        }
                    }
                    .popup($popup)
                    Pill(title: String(localized: "Try again"), wide: true) { attempt += 1 }
                } else if let way = problem.fix, let fix {
                    Pill(title: way.title, wide: true, loud: true) { fix(way) }
                    if !problem.isFinal { Pill(title: String(localized: "Try again"), wide: true) { attempt += 1 } }
                } else if !problem.isFinal {
                    Pill(title: String(localized: "Try again"), wide: true, loud: true) { attempt += 1 }
                }
                HStack(spacing: 0) {
                    QuietButton(title: hasCopied ? String(localized: "Copied") : String(localized: "Copy log"),
                                icon: hasCopied ? "check" : "copy") {
                        UIPasteboard.general.string = log.exportText
                        hasCopied = true
                    }
                    QuietButton(title: String(localized: "Close")) { dismiss() }
                }
            }
        }
    }

    @MainActor private func reach(_ index: Int) async {
        guard !Task.isCancelled, index == 0 || index > step, plan.steps.indices.contains(index) else { return }
        if index > 0 { try? await Task.sleep(for: .milliseconds(500)) }
        let total = Double(max(plan.steps.count, 1))
        pace.go(from: Double(index) / total, to: Double(index + 1) / total)
        withAnimation(.smooth(duration: 0.55)) { step = index }
        log.add(plan.steps[index].title.lowercased(), .debug)
    }

    @Sendable private func run() async {
        let previewFailure = device.failsNext
        if previewFailure != nil { device.failsNext = nil }

        pace.restart()
        withAnimation(Motion.glide) {
            phase = .running
            step = 0
            problem = .unknown
            failureTitle = nil
            failureLine = nil
            hasCopied = false
        }
        on(.began)
        log.add("$ \(plan.command)", .command)

        let total = Double(max(plan.steps.count, 1))

        do {
            if let work = plan.work {
                await reach(0)
                try await work { index in await reach(index) }
                try await Task.sleep(for: .milliseconds(500))
            } else if let previewFailure {
                let last = min(max(plan.weakStep, 0), max(plan.steps.count - 1, 0))
                if plan.steps.isEmpty {
                    throw ProblemError(problem: previewFailure, technical: "Simulated failure for \(plan.command)")
                }
                for index in 0...last {
                    pace.go(from: Double(index) / total, to: Double(index + 1) / total)
                    withAnimation(.smooth(duration: 0.55)) { step = index }
                    log.add(plan.steps[index].title.lowercased(), .debug)
                    try await Task.sleep(for: .milliseconds(1100))
                    if index == last {
                        throw ProblemError(problem: previewFailure, technical: "Simulated failure for \(plan.command)")
                    }
                }
            } else if let operation = plan.operation {
                if !plan.steps.isEmpty {
                    pace.go(from: 0, to: 1 / total)
                    log.add(plan.steps[0].title.lowercased(), .debug)
                }
                try await operation { index in
                    let clamped = min(max(index, 0), max(plan.steps.count - 1, 0))
                    // Progress only moves forward. A late or stale callback must
                    // never take the marker back to an earlier step.
                    guard clamped > step else { return }
                    for skipped in (step + 1)...clamped where skipped < plan.steps.count {
                        log.add(plan.steps[skipped].title.lowercased(), .debug)
                    }
                    pace.go(from: Double(clamped) / total, to: Double(clamped + 1) / total)
                    withAnimation(.smooth(duration: 0.55)) { step = clamped }
                }
            } else {
                for index in plan.steps.indices {
                    pace.go(from: Double(index) / total, to: Double(index + 1) / total)
                    withAnimation(.smooth(duration: 0.55)) { step = index }
                    log.add(plan.steps[index].title.lowercased(), .debug)
                    try await Task.sleep(for: .milliseconds(1100))
                }
            }
            if Task.isCancelled { return }
            pace.finish()
            withAnimation(.smooth(duration: 0.55)) { (phase, step) = (.done, plan.steps.count) }
            log.add(plan.finish.lowercased())
            on(.done)
            guard plan.next != nil else { return }
            // Long enough to see that it worked. Cancel still stops it here.
            do { try await Task.sleep(for: .milliseconds(1300)) } catch { return }
            on(.next)
        } catch is CancellationError {
            // The sheet was closed. DeviceService and Device own the ongoing work.
        } catch {
            if Task.isCancelled { return }
            let known = error as? ProblemError
            let problem = Problem.from(error)
            failureTitle = known?.title
            failureLine = known?.line
            pace.stop()
            withAnimation(Motion.glide) {
                phase = .failed
                self.problem = problem
                // Keep the real step where the failure happened. Only simulated
                // failures jump back to their designed weak step.
                if previewFailure != nil { step = min(step, plan.weakStep) }
            }
            log.add((error as? AppleIDError)?.logText ?? error.localizedDescription, .error)
            on(.failed)
        }
    }
}

/// The second choice under a wide button.
struct QuietButton: View {
    let title: String
    var icon: String?
    var color: Color = Palette.quiet
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Icon(icon, size: 20) }
                Text(title).font(TextStyle.row.font)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(Pressable())
    }
}
