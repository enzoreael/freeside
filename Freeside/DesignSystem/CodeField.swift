import SwiftUI

/// Six boxes for the code from Apple. Every number comes out of a blur, without any color or glow, and the frame glides on to the next box.
/// It goes on by itself with the last one, so there is no button.
struct CodeField: View {
    enum Phase { case typing, checking, right, wrong }

    @Binding var code: String
    let phase: Phase
    /// Counts up with every wrong code, and the row shakes its head.
    let misses: Int
    let submit: () -> Void

    static let length = 6
    /// What stands in the boxes. A pasted code comes in one number after the other.
    @State private var shown: [Character] = []
    @FocusState private var isTyping: Bool
    @Namespace private var space
    @ScaledMetric(relativeTo: .title2) private var height: CGFloat = 58
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        field
            .onAppear { isTyping = true }
            .onChange(of: code) { _, new in
                let clean = String(new.filter { $0.isNumber }.prefix(Self.length))
                if clean != new { code = clean }
            }
            .task(id: code) { await catchUp() }
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: shown.count) { old, new in new > old }
            .sensoryFeedback(.success, trigger: phase) { _, new in new == .right }
    }

    /// One real field over the boxes, so pasting and the code out of a message work as everywhere.
    private var field: some View {
        TextField("", text: $code)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .focused($isTyping)
            .foregroundStyle(.clear)
            .tint(.clear)
            .frame(maxWidth: .infinity, minHeight: height)
            .contentShape(.rect)
            .background { boxes.allowsHitTesting(false) }
            .allowsHitTesting(phase == .typing || phase == .wrong)
            .accessibilityLabel("Code with six numbers")
    }

    /// Brings the boxes to what was typed, and hands the code over once the last number can be seen.
    private func catchUp() async {
        let goal = Array(code)
        let same = zip(shown, goal).prefix { $0 == $1 }.count
        if shown.count > same { withAnimation(.smooth(duration: 0.35)) { shown.removeLast(shown.count - same) } }
        while shown.count < goal.count {
            withAnimation(.spring(duration: 0.5, bounce: 0.18)) { shown.append(goal[shown.count]) }
            do { try await Task.sleep(for: .milliseconds(goal.count == shown.count ? 320 : 75)) } catch { return }
        }
        if goal.count == Self.length { submit() }
    }

    private var boxes: some View {
        let calm = isCalm
        return HStack(spacing: 8) { ForEach(0..<Self.length, id: \.self, content: box) }
            .keyframeAnimator(initialValue: 0.0, trigger: misses) { row, shift in
                row.offset(x: calm ? 0 : shift)
            } keyframes: { _ in
                CubicKeyframe(11, duration: 0.08)
                CubicKeyframe(-9, duration: 0.1)
                CubicKeyframe(6, duration: 0.1)
                CubicKeyframe(-3, duration: 0.1)
                CubicKeyframe(0, duration: 0.12)
            }
    }

    private func box(_ index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let isFilled = index < shown.count
        return ZStack {
            if isFilled {
                Text(String(shown[index]))
                    .font(.title.weight(.semibold).monospacedDigit())
                    .foregroundStyle(phase == .right ? Palette.good : Palette.ink)
                    .transition(OutOfTheBlur(isCalm: isCalm))
            }
        }
        .frame(maxWidth: .infinity, minHeight: height)
        .pane(in: shape, strength: isFilled ? 0.11 : 0.06)
        .overlay { shape.strokeBorder(Palette.fail.opacity(phase == .wrong ? 0.55 : 0), lineWidth: 1.2) }
        .overlay { shape.strokeBorder(Palette.good, lineWidth: 1.5).opacity(phase == .right ? 1 : 0) }
        .overlay { if phase == .checking { wave(shape, index) } }
        .overlay {
            if index == shown.count, phase == .typing || phase == .wrong {
                shape.strokeBorder(Palette.steel, lineWidth: 1.6)
                    .matchedGeometryEffect(id: "next", in: space)
            }
        }
        // One box after the other turns green.
        .animation(.smooth(duration: 0.35).delay(phase == .right ? Double(index) * 0.055 : 0), value: phase)
    }

    /// While Apple checks it a light runs through the boxes, so it never looks stuck.
    private func wave(_ shape: RoundedRectangle, _ index: Int) -> some View {
        TimelineView(.animation) { clock in
            let time = clock.date.timeIntervalSinceReferenceDate
            let light = pow(max(0, sin(time * 4.2 - Double(index) * 0.75)), 2)
            shape.strokeBorder(Palette.lightSteel, lineWidth: 1.6)
                .opacity(light * 0.95)
        }
        .transition(.opacity)
    }
}

/// Large and blurred at first, then sharp. Leaving it gets smaller and blurs away.
private struct OutOfTheBlur: Transition {
    var isCalm = false

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .scaleEffect(isCalm || phase.isIdentity ? 1 : phase == .willAppear ? 1.9 : 0.6)
            .blur(radius: phase.isIdentity ? 0 : 16)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}
