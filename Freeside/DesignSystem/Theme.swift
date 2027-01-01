import SwiftUI

/// Black page, native Liquid Glass on top of it, and one steel blue.
enum Palette {
    static let page = Color.black
    static let card = Color(hex: 0x151517)
    /// The tint of the glass sheets are made of.
    static let sheet = Color(hex: 0x19191B)
    static let raised = Color(hex: 0x1F1F22)

    static let ink = Color.white
    static let quiet = Color(hex: 0xA1A1AA)
    static let faint = Color(hex: 0x85858E)
    static let onInk = Color.black

    static let steel = Color(hex: 0x6E93C6)
    static let lightSteel = Color(hex: 0xB9D0F2)
    static let good = Color(hex: 0x5ED38A)
    static let warn = Color(hex: 0xF0AE52)
    static let fail = Color(hex: 0xFF7B7F)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// The system font, so type and glass belong together. All follow Dynamic Type.
enum TextStyle {
    case heading, row, line, label, mono

    var font: Font {
        switch self {
        case .heading: .title2.weight(.semibold)
        case .row: .body
        case .line: .subheadline
        case .label: .subheadline.weight(.medium)
        case .mono: .caption.monospaced()
        }
    }
}

/// What content stands on. Glass is for what floats above the page: bars, buttons, sheets and the banner on Home.
/// Cards are calm and flat, so text is easy to read and the glass that is left means something.
struct CardSurface: ViewModifier {
    /// For the few that may shine: the status on Home and the facts on an app's page. Both lie right under a gradient,
    /// and that is what glass is good for. Everything else stays flat.
    var isGlass = false
    /// Set to true to have the cards back in Liquid Glass everywhere.
    static let isGlassEverywhere = ProcessInfo.processInfo.arguments.contains("-glass-cards")

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.card, style: .continuous)
        if isGlass || Self.isGlassEverywhere {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(Palette.card, in: shape)
        }
    }
}

extension View {
    func onCard(isGlass: Bool = false) -> some View { modifier(CardSurface(isGlass: isGlass)) }

    func style(_ style: TextStyle, _ color: Color = Palette.ink) -> some View {
        font(style.font).foregroundStyle(color)
    }
}

enum Metrics {
    static let margin: CGFloat = 16
    static let card: CGFloat = 26
    static let row: CGFloat = 50
}

enum Motion {
    static let quick = Animation.smooth(duration: 0.18)
    static let glide = Animation.smooth(duration: 0.3)
}
