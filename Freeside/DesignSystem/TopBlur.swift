import SwiftUI
import UIKit

/// The blur at the top of every scrolled page. It is strongest behind the clock and runs out softly below the bar,
/// so there is never a strip, a line or an edge.
///
/// It replaces the system's scroll edge effect on purpose. That one is a hard strip with a line on some iOS versions,
/// so do not turn it back on.
private struct TopBlur: ViewModifier {
    /// Scrolling this far changes nothing yet, for pages that open with a cover.
    let start: CGFloat
    /// How far below the bar the blur runs out.
    let reach: CGFloat
    /// 0 at rest, 1 once content is under the bar.
    @State private var amount: CGFloat = 0
    @State private var isLeaving = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { [start] space in
                let offset = space.contentOffset.y + space.contentInsets.top - start
                return (min(max(offset / 28, 0), 1) * 28).rounded() / 28
            } action: { old, new in (isLeaving, amount) = (new < old, new) }
            .scrollEdgeEffectHidden(true, for: .top)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .overlay(alignment: .top) {
                Color.clear.frame(height: reach)
                    .background {
                        // There before anything sharp gets behind the title, and leaves softly.
                        Haze(amount: amount).animation(isLeaving ? .smooth(duration: 0.35) : nil, value: amount).ignoresSafeArea(edges: .top)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }

    /// Animatable, because a UIKit view does not get the steps in between by itself.
    private struct Haze: View, Animatable {
        var amount: CGFloat
        var animatableData: CGFloat { get { amount } set { amount = newValue } }

        var body: some View {
            ZStack {
                FadingBlur(radius: 5 * min(max(amount, 0), 1))
                LinearGradient(stops: TopBlur.shade, startPoint: .top, endPoint: .bottom).opacity(amount)
            }
        }
    }

    /// A little of the page's black, so the name and the clock stay readable over bright pictures.
    private static let shade: [Gradient.Stop] = (0...12).map { step in
        let place = Double(step) / 12
        return .init(color: Palette.page.opacity(0.62 * FadingBlur.strength(at: place, from: 0.40)), location: place)
    }
}

extension View {
    func blursAtTop(after start: CGFloat = 0, reach: CGFloat = 14) -> some View {
        modifier(TopBlur(start: start, reach: reach))
    }
}

/// A blur whose radius shrinks from top to bottom. Nothing is tinted, so on the black page it cannot be seen at all.
///
/// SwiftUI has no blur like this, so it borrows Core Animation's own `variableBlur` filter by name. That is private API:
/// fine for a sideloaded app, not allowed on the App Store. If a system does not have it, only the shade is left.
struct FadingBlur: UIViewRepresentable {
    var radius: CGFloat
    /// Strongest at the bottom instead.
    var isBelow = false

    /// 1 at the top, 0 at the bottom, with no corner anywhere in between.
    nonisolated static func strength(at place: Double, from start: Double = 0.30) -> Double {
        let fall = min(max((place - start) / (1 - start), 0), 1)
        return 1 - fall * fall * (3 - 2 * fall)
    }

    func makeUIView(context: Context) -> FadingBlurView { FadingBlurView(isBelow: isBelow) }
    func updateUIView(_ view: FadingBlurView, context: Context) { view.radius = radius }
}

final class FadingBlurView: UIVisualEffectView {
    var radius: CGFloat = 0 { didSet { if radius != oldValue { apply() } } }

    private let isBelow: Bool

    init(isBelow: Bool = false) {
        self.isBelow = isBelow
        super.init(effect: UIBlurEffect(style: .regular))
        isUserInteractionEnabled = false
        apply()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply()
    }

    private func apply() {
        // The first view holds what is behind, the others only tint it.
        for tint in subviews.dropFirst() { tint.alpha = 0 }
        guard let backdrop = subviews.first else { return }
        guard radius > 0, let filter = Self.filter(radius: radius, mask: isBelow ? Self.maskBelow : Self.mask) else {
            backdrop.alpha = 0
            return
        }
        backdrop.alpha = 1
        backdrop.layer.filters = [filter]
        backdrop.layer.setValue(traitCollection.displayScale, forKey: "scale")
    }

    private static func filter(radius: CGFloat, mask: CGImage?) -> NSObject? {
        let make = NSSelectorFromString("filterWithType:")
        guard let kind = NSClassFromString("CAFilter") as? NSObject.Type, kind.responds(to: make),
              let filter = kind.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject else { return nil }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(mask, forKey: "inputMaskImage")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        return filter
    }

    /// How much of the radius each height gets.
    private static let mask = makeMask(isBelow: false)
    private static let maskBelow = makeMask(isBelow: true)

    private static func makeMask(isBelow: Bool) -> CGImage? {
        let height = 256
        guard let context = CGContext(
            data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        for row in 0..<height {
            let up = (Double(row) + 0.5) / Double(height)
            let place = isBelow ? up : 1 - up
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: FadingBlur.strength(at: place))
            context.fill(CGRect(x: 0, y: row, width: 1, height: 1))
        }
        return context.makeImage()
    }
}
