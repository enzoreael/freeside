import SwiftUI

/// What just happened with one tap, and how to take it back.
struct Gone: Identifiable {
    let id = UUID()
    let text: String
    /// Something was added, so a green check stands in front.
    var isGood = false
    var button = String(localized: "Undo")
    /// Nil when there is nothing to take back.
    var action: (() -> Void)?
}

extension View {
    /// A small glass bar at the bottom for a few seconds. For whatever is deleted without asking first, and to say that something worked.
    func undoBar(_ gone: Gone?, forget: @escaping () -> Void) -> some View { modifier(UndoBar(gone: gone, forget: forget)) }
}

private struct UndoBar: ViewModifier {
    let gone: Gone?
    let forget: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var isSpoken

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let gone {
                    HStack(spacing: 14) {
                        HStack(spacing: 8) {
                            if gone.isGood { Icon("check", size: 18).foregroundStyle(Palette.good) }
                            Text(gone.text).style(.line).lineLimit(2)
                        }
                        if let action = gone.action {
                            Button {
                                withAnimation(Motion.glide) {
                                    action()
                                    forget()
                                }
                            } label: {
                                Text(gone.button).font(TextStyle.line.font.weight(.semibold)).foregroundStyle(Palette.lightSteel)
                                    .frame(minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(Pressable())
                        }
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 20)
                    // Dark enough that what lies behind does not mix with the words.
                    .glassEffect(.regular.tint(Palette.sheet.opacity(0.85)).interactive(), in: .capsule)
                    .padding(.horizontal, Metrics.margin)
                    .padding(.bottom, 12)
                    .id(gone.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.glide, value: gone?.id)
            .sensoryFeedback(.success, trigger: gone?.id) { _, new in new != nil && gone?.isGood == true }
            .task(id: gone?.id) {
                guard let gone else { return }
                let spoken = gone.action == nil
                    ? gone.text
                    : String(format: String(localized: "%@. %@"), gone.text, gone.button)
                AccessibilityNotification.Announcement(spoken).post()
                try? await Task.sleep(for: .seconds(isSpoken ? 15 : 6))
                if !Task.isCancelled { withAnimation(Motion.glide) { forget() } }
            }
    }
}
