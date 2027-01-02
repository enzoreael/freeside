import SwiftUI

/// The band behind an app's icon. It is lit like our steel, dark at the top left and bright toward the
/// lower right, in the colors of the icon. The swallow lies in it, barely there, and all of it fades into the page.
struct Cover: View {
    let art: String?
    @State private var colors: IconColors?

    var body: some View {
        ZStack {
            if let colors {
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [0.5, 0], [1, 0],
                        [0, 0.42], [0.62, 0.36], [1, 0.52],
                        [0, 1], [0.44, 1], [1, 1]
                    ],
                    colors: colors.mesh,
                    smoothsColors: true
                )
                .overlay(alignment: .topTrailing) {
                    Bird().fill(.white.opacity(0.08))
                        .frame(width: 214, height: 214)
                        .padding(.trailing, 14)
                        .padding(.top, 34)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0), .init(color: .black, location: 0.50),
                    .init(color: .black.opacity(0.72), location: 0.66),
                    .init(color: .black.opacity(0.26), location: 0.84), .init(color: .clear, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .accessibilityHidden(true)
        .task(id: art) {
            let found = await IconColors.read(art)
            withAnimation(Motion.glide) { colors = found }
        }
    }
}

/// The main color of an icon, and a second one when it has one.
struct IconColors: Equatable {
    var hue: Double
    var second: Double
    /// 1 is as rich as our steel, 0 is gray.
    var richness: Double

    /// Saturation and brightness come from the logo's steel, only the hues are the icon's.
    var mesh: [Color] {
        func color(_ hue: Double, _ saturation: Double, _ brightness: Double) -> Color {
            Color(hue: hue, saturation: min(1, saturation * richness), brightness: brightness)
        }
        let night = color(hue, 0.80, 0.05)
        let deep = color(hue, 0.80, 0.19)
        let body = color(hue, 0.70, 0.40)
        let light = color(second, 0.52, 0.70)
        return [
            night, color(hue, 0.80, 0.12), deep,
            deep, body, light,
            color(hue, 0.76, 0.28), color(second, 0.68, 0.42), color(second, 0.60, 0.52)
        ]
    }

    private static var known: [String: IconColors] = [:]

    /// For apps without a picture, to go with their letter.
    private static let steel = IconColors(hue: 0.6, second: 0.6, richness: 1)

    static func read(_ art: String?) async -> IconColors? {
        guard let art else { return steel }
        if let colors = known[art] { return colors }
        var image: UIImage?
        if art.hasPrefix("asset:") {
            image = UIImage(named: "Art/\(art.dropFirst(6))")
        } else if let address = Artwork.address(art) {
            image = await Pictures.load(address)
        }
        guard let icon = image?.cgImage, let colors = IconColors(icon) else { return steel }
        known[art] = colors
        return colors
    }

    init(hue: Double, second: Double, richness: Double) {
        (self.hue, self.second, self.richness) = (hue, second, richness)
    }

    init?(_ icon: CGImage) {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }

        // How much of each hue there is. Strong and bright pixels count for more.
        var weights = [Double](repeating: 0, count: 24)
        var saturations = [Double](repeating: 0, count: 24)
        var seen = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 127 {
            seen += 1
            var (hue, saturation, brightness): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
            UIColor(
                red: CGFloat(pixels[index]) / 255, green: CGFloat(pixels[index + 1]) / 255,
                blue: CGFloat(pixels[index + 2]) / 255, alpha: 1
            ).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
            let weight = Double(saturation * brightness)
            let slot = min(23, Int(hue * 24))
            weights[slot] += weight
            saturations[slot] += Double(saturation) * weight
        }
        guard seen > 0, let main = weights.indices.max(by: { weights[$0] < weights[$1] }) else { return nil }

        let strength = weights.reduce(0, +) / seen
        func middle(_ slot: Int) -> Double { (Double(slot) + 0.5) / 24 }
        func distance(_ a: Int, _ b: Int) -> Int { min(abs(a - b), 24 - abs(a - b)) }
        let other = weights.indices
            .filter { distance($0, main) >= 2 && weights[$0] > weights[main] * 0.18 }
            .max { weights[$0] < weights[$1] }

        hue = middle(main)
        second = middle(other ?? main)
        // Black and white icons stay gray instead of picking up a stray hue.
        richness = strength < 0.03 ? 0 : min(1.15, max(0.45, saturations[main] / weights[main] / 0.6))
    }
}

/// The cover is gone after this much scrolling.
private nonisolated let coverFade: CGFloat = 44

/// A page that opens with a cover: apps and sources share it. The cover stretches when pulled,
/// fades as it scrolls away, and the name comes to the middle of the bar.
struct CoverPage<Content: View>: View {
    let art: String?
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .background(alignment: .top) {
                    Cover(art: art).frame(height: 236)
                        .padding(.top, -116)
                        .visualEffect { band, space in
                            let offset: CGFloat = space.frame(in: .scrollView).minY
                            let span: CGFloat = max(space.size.height, 1)
                            let stretch: CGFloat = 1 + max(0, offset) / span
                            let fade: CGFloat = 1 + min(0, offset) / coverFade
                            return band
                                .scaleEffect(y: stretch, anchor: .bottom)
                                .opacity(Double(fade))
                        }
                }
        }
        .scrollIndicators(.hidden)
        .background(Palette.page, ignoresSafeAreaEdges: .all)
        .titleOnScroll(title, after: 76, coverFade: coverFade)
    }
}

/// What stands on a cover: the picture, the name, and a line or two.
struct CoverHeader<Lines: View>: View {
    let art: String?
    let title: String
    @ViewBuilder var lines: Lines

    var body: some View {
        HStack(spacing: 16) {
            Artwork(art: art, name: title, size: 88)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title.weight(.semibold)).foregroundStyle(Palette.ink)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                lines
            }
            Spacer(minLength: 0)
        }
    }
}
