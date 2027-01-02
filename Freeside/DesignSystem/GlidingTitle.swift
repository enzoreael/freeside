import SwiftUI

/// The large title at the top left travels to the middle of the bar while the page scrolls, and shrinks on the way.
/// It is one and the same text the whole time. The system swaps two texts instead, which jumps.
///
/// The scrolling only says where the title belongs, a soft spring takes it there. Slowly it stays with the finger. With a fast
/// flick it still takes its time, because half the width of the screen in one or two frames looks like a jump.
private struct GlidingTitle: ViewModifier {
    let title: String
    @State private var scroll = Scroll()

    /// Only the title watches this, so the page itself is not drawn again while it scrolls.
    @Observable final class Scroll {
        /// 0 at the top left, 1 in the middle.
        var progress: CGFloat = 0
        /// How far the page is pulled down.
        var pull: CGFloat = 0
        /// The way is done after this much scrolling. Less on a page that cannot scroll that far.
        @ObservationIgnored var distance = GlidingTitle.distance
    }

    nonisolated static let distance: CGFloat = 80

    private struct Place: Equatable { var offset: CGFloat; var distance: CGFloat }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Place.self) { space in
                let room = space.contentSize.height + space.contentInsets.top + space.contentInsets.bottom - space.containerSize.height
                // On a page that hardly scrolls the title stays where it is.
                let distance = room < 24 ? .infinity : min(room, Self.distance)
                return Place(offset: max(-160, min(space.contentOffset.y + space.contentInsets.top, Self.distance)), distance: distance)
            } action: { _, place in
                scroll.distance = place.distance
                let progress = min(max(0, place.offset) / place.distance, 1)
                if scroll.progress != progress { scroll.progress = progress }
                let pull = max(0, -place.offset)
                if scroll.pull != pull { scroll.pull = pull }
            }
            .scrollTargetBehavior(Settles(scroll: scroll))
            .navigationTitle(LocalizedStringKey(title))
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Label(title: title, scroll: scroll) } }
    }

    private struct Label: View {
        let title: String
        let scroll: Scroll

        var body: some View {
            // The small title holds the place in the middle, the large one is drawn from there.
            Text(LocalizedStringKey(title)).font(.headline).lineLimit(1).fixedSize().hidden()
                .overlay {
                    GeometryReader { space in
                        let small = space.frame(in: .global)
                        Travelling(title: title, progress: scroll.progress, pull: scroll.pull, small: small)
                            .position(x: small.width / 2, y: small.height / 2)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(LocalizedStringKey(title))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private struct Travelling: View {
        let title: String
        let progress: CGFloat
        let pull: CGFloat
        /// Where the small title stands.
        let small: CGRect
        @State private var width: CGFloat = 0

        var body: some View {
            // Slow at both ends, so it neither starts nor lands with a jerk.
            let way = progress * progress * (3 - 2 * progress)
            let size = width > 0 ? small.width / width : 0.5
            let scale = 1 + (size - 1) * way + min(pull / 900, 0.12)
            let start = Metrics.margin + width * scale / 2
            Text(LocalizedStringKey(title)).font(.largeTitle.bold()).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .scaleEffect(scale)
                .offset(x: (start - small.midX) * (1 - way))
                // A new spring takes over the speed of the last one, so many small steps become one movement.
                .animation(.smooth(duration: 0.45), value: progress)
                .opacity(width > 0 ? 1 : 0)
        }
    }
}

/// Letting go halfway never leaves the title halfway. The page settles at the nearer end.
private struct Settles: ScrollTargetBehavior {
    let scroll: GlidingTitle.Scroll

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let end = scroll.distance
        guard context.axes.contains(.vertical), end.isFinite else { return }
        let place = target.rect.minY
        if place > 0, place < end { target.rect.origin.y = place < end * 0.45 ? 0 : end }
    }
}

extension View {
    func glidingTitle(_ title: String) -> some View { modifier(GlidingTitle(title: title)) }
}
