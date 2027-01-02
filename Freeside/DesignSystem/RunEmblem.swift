import SwiftUI

/// The picture on a progress sheet: the icon of an app, and the progress draws the outline around it.
struct RunEmblem: View {
    enum State { case running, done, failed }

    let art: String?
    let name: String
    let pace: Pace
    let state: State

    private var color: Color {
        switch state {
        case .running: Palette.steel
        case .done: Palette.good
        case .failed: Palette.fail
        }
    }

    var body: some View {
        Artwork(art: art, name: name, size: 60)
            .id(name)
            .transition(.opacity)
            .padding(8)
            .background { outline }
        .overlay(alignment: .bottomTrailing) { mark }
        .accessibilityHidden(true)
    }

    private var outline: some View {
        let shape = OutlineFromTop(radius: 22, inset: 1.75)
        return ZStack {
            shape.stroke(.white.opacity(0.12), lineWidth: 3.5)
            Paced(pace: pace) { value, _ in
                shape.trim(from: 0, to: value).stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .opacity(value > 0.002 ? 1 : 0)
            }
            .animation(Motion.glide, value: state)
        }
    }

    @ViewBuilder private var mark: some View {
        if state != .running {
            Icon(state == .done ? "check" : "close", size: 13).foregroundStyle(Palette.onInk)
                .frame(width: 22, height: 22)
                .background(color, in: .circle)
                .padding(2.5)
                .background(Palette.sheet, in: .circle)
                .offset(x: 6, y: 6)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        }
    }
}

/// A rounded rectangle that is drawn from the middle of the top edge and runs clockwise, so progress starts at the top.
private struct OutlineFromTop: Shape {
    let radius: CGFloat
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        let radius = min(radius, box.width / 2, box.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: box.midX, y: box.minY))
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.minY), radius: radius)
        path.closeSubpath()
        return path
    }
}

/// The top of everything in the install flow: the picture at the left, next to it the title, one line, and the ID.
/// It stays in place from the question to the end, only the outline and the words change. The user wants it this way.
struct RunHeader<Picture: View>: View {
    let title: String
    var line: String?
    /// The bundle ID of the app.
    var detail: String?
    /// The line says what went wrong instead of the usual one.
    var isProblem = false
    /// Empty when it is about the iPhone itself. Then the progress runs around the whole sheet.
    @ViewBuilder let picture: Picture

    var body: some View {
        HStack(spacing: 16) {
            picture
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title)).style(.heading).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(title).transition(.blurReplace)
                if let line, !line.isEmpty {
                    Text(LocalizedStringKey(line)).style(.line, isProblem ? Palette.fail : Palette.quiet).fixedSize(horizontal: false, vertical: true)
                        .id(line).transition(.blurReplace)
                }
                if let detail, !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(Palette.lightSteel.opacity(0.85))
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
