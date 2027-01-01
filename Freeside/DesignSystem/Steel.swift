import SwiftUI

/// The logo's steel gradient, at 165 degrees whatever the shape. Only for the hero and the app icon.
struct Steel: View {
    private static let stops: [Gradient.Stop] = [
        .init(color: Color(hex: 0x020409), location: 0),
        .init(color: Color(hex: 0x0A1730), location: 0.40),
        .init(color: Color(hex: 0x29477A), location: 0.75),
        .init(color: Color(hex: 0x6E93C6), location: 1)
    ]

    var body: some View {
        GeometryReader { space in
            let size = space.size
            let angle = 165 * Double.pi / 180
            let half = (size.width * abs(sin(angle)) + size.height * abs(cos(angle))) / 2
            let x = half * sin(angle) / max(size.width, 1)
            let y = half * -cos(angle) / max(size.height, 1)
            LinearGradient(
                stops: Self.stops,
                startPoint: UnitPoint(x: 0.5 - x, y: 0.5 - y),
                endPoint: UnitPoint(x: 0.5 + x, y: 0.5 + y)
            )
        }
        .accessibilityHidden(true)
    }
}
