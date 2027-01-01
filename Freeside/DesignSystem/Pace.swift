import SwiftUI

/// How far something is, as a movement and not as a number. It never jumps and never stands still:
/// inside a step it creeps on, slower and slower but without a stop, and a new step is caught up with softly.
///
/// Give it the real percentage with `go(from:to:)` if the engine has one, with a goal a little ahead.
struct Pace: Equatable {
    private var origin = 0.0
    private var base = 0.0
    private var goal = 0.0
    private var start = Date.now
    /// Nothing moves any more. It is done or it failed.
    private(set) var isOver = false

    func value(at now: Date) -> Double {
        let time = max(0, now.timeIntervalSince(start))
        // Half of the way after two seconds, three quarters after six, and always a bit more.
        let creep = isOver ? 1 : time / (time + 2) * 0.96
        let aim = base + (goal - base) * creep
        let part = min(time / 0.9, 1)
        let ease = part * part * (3 - 2 * part)
        return origin + (aim - origin) * ease
    }

    /// The next step begins at `base` and would end at `goal`, both from 0 to 1.
    mutating func go(from base: Double, to goal: Double) {
        let now = Date.now
        origin = value(at: now)
        (self.base, self.goal, start, isOver) = (max(base, origin), max(goal, origin), now, false)
    }

    /// Not begun and nothing to draw again and again for.
    static var empty: Pace {
        var pace = Pace()
        pace.stop()
        return pace
    }

    mutating func restart() { self = Pace() }

    mutating func finish() {
        origin = value(at: .now)
        (base, goal, start, isOver) = (1, 1, .now, true)
    }

    /// Stays exactly where it is.
    mutating func stop() {
        let here = value(at: .now)
        (origin, base, goal, start, isOver) = (here, here, here, .now, true)
    }
}

/// Draws its content with the current value, for as long as something moves.
struct Paced<Content: View>: View {
    let pace: Pace
    /// The value from 0 to 1, and the seconds, for a light that runs along.
    @ViewBuilder let content: (Double, Double) -> Content

    @State private var rests = false

    var body: some View {
        TimelineView(.animation(paused: rests)) { clock in
            content(pace.value(at: clock.date), clock.date.timeIntervalSinceReferenceDate)
        }
        .task(id: pace.isOver) {
            rests = false
            guard pace.isOver else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { rests = true }
        }
    }
}

// MARK: - Around the sheet

/// What a progress sheet tells the sheet around it: draw the progress on your edge.
struct SheetLine: Equatable {
    var pace: Pace
    var state: RunEmblem.State

    struct Key: PreferenceKey {
        static var defaultValue: SheetLine? { nil }
        static func reduce(value: inout SheetLine?, nextValue: () -> SheetLine?) { value = nextValue() ?? value }
    }
}

/// A fine line that begins in the middle of the upper edge, grows to the left and to the right at once and then runs down
/// both sides. It fades out before the lower corners: closed all around it looks as if the sheet were selected.
/// A light keeps running along it, so it never looks stuck.
struct SheetEdge: View {
    let line: SheetLine
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var isCalm

    private var color: Color {
        switch line.state {
        case .running: Palette.steel
        case .done: Palette.good
        case .failed: Palette.fail
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Paced(pace: line.pace) { value, seconds in
            ZStack {
                // Hardly a glow, only so the line belongs to the glass.
                shape.strokeBorder(color, lineWidth: 5).blur(radius: 8).opacity(0.3)
                    .mask { DownBothSides(from: 0, to: value, radius: radius).blur(radius: 16) }
                shape.strokeBorder(color, lineWidth: 2)
                    .mask { DownBothSides(from: 0, to: value, radius: radius).blur(radius: 7) }
                if line.state == .running, !isCalm {
                    let turn = (seconds / 2.8).truncatingRemainder(dividingBy: 1)
                    let place = turn * (value + 0.2)
                    shape.strokeBorder(Palette.lightSteel, lineWidth: 2)
                        .mask { DownBothSides(from: max(0, place - 0.2), to: min(place, value), radius: radius).blur(radius: 14) }
                        .opacity(sin(turn * .pi) * 0.9)
                }
            }
            .mask { fade }
        }
        .animation(Motion.glide, value: line.state)
        .clipShape(shape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var fade: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 90)
            Color.clear.frame(height: radius * 0.8)
        }
    }
}

/// The part of an edge between two places, on both sides. 0 is the middle at the top, 1 is where the lower corners begin.
private struct DownBothSides: Shape {
    var from: Double
    var to: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard to > from else { return Path() }
        let (width, height) = (rect.width / 2, rect.height)
        let length = width + height - radius * 0.8
        let center = CGPoint(x: rect.midX, y: rect.midY)

        /// A place on the right half, seen from the middle. Pushed out, so the soft end of the mask does not eat the line.
        func place(_ part: Double) -> CGPoint {
            let way = part * length
            let point = way < width ? CGPoint(x: way, y: -height / 2) : CGPoint(x: width, y: way - width - height / 2)
            return CGPoint(x: point.x * 1.4, y: point.y * 1.4)
        }

        let corner = width / length
        let points = ([from] + (corner > from && corner < to ? [corner] : []) + [to]).map(place)
        var path = Path()
        for side in [1.0, -1.0] {
            path.move(to: center)
            for point in points { path.addLine(to: CGPoint(x: center.x + point.x * side, y: center.y + point.y)) }
            path.closeSubpath()
        }
        return path
    }
}
