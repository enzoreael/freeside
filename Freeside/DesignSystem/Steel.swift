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
            let width: Double = space.size.width
            let height: Double = space.size.height
            let angle: Double = 165 * Double.pi / 180
            let spanX: Double = width * abs(sin(angle))
            let spanY: Double = height * abs(cos(angle))
            let half: Double = (spanX + spanY) / 2
            let offsetX: Double = half * sin(angle) / max(width, 1)
            let offsetY: Double = half * -cos(angle) / max(height, 1)
            LinearGradient(
                stops: Self.stops,
                startPoint: UnitPoint(x: 0.5 - offsetX, y: 0.5 - offsetY),
                endPoint: UnitPoint(x: 0.5 + offsetX, y: 0.5 + offsetY)
            )
        }
        .accessibilityHidden(true)
    }
}
