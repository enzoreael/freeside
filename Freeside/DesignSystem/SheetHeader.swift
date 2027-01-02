import SwiftUI

/// The top of a sheet: what it is about, a title, one line.
///
/// With the picture of an app or a source it stands at the left, just like the progress of an install (`RunHeader`).
/// A short question without a picture stands in the middle.
struct SheetHeader: View {
    enum Picture {
        case app(art: String?, name: String)
        /// Several apps next to each other.
        case apps([(art: String?, name: String)])
        case icon(String, Color)
        case none
    }

    var picture = Picture.none
    let title: String
    var text: String?
    /// Small below it, such as the bundle ID.
    var detail: String?
    /// The line says what went wrong. It takes the place of the usual one, so nothing below it moves.
    var isProblem = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        switch picture {
        case .app(let art, let name):
            RunHeader(title: title, line: text, detail: detail) { Artwork(art: art, name: name, size: 68) }
        case .apps(let apps):
            RunHeader(title: title, line: text, detail: detail) { pile(apps) }
        default: middle
        }
    }

    /// Two apps, the second one looking out behind the first.
    private func pile(_ apps: [(art: String?, name: String)]) -> some View {
        ZStack(alignment: .topLeading) {
            if apps.count > 1 {
                Artwork(art: apps[1].art, name: apps[1].name, size: 52).opacity(0.55).offset(x: 16, y: 16)
            }
            if let first = apps.first {
                Artwork(art: first.art, name: first.name, size: apps.count > 1 ? 52 : 68)
            }
        }
        .frame(width: 68, height: 68, alignment: .topLeading)
    }

    private var middle: some View {
        VStack(spacing: 16) {
            emblem
            VStack(spacing: 6) {
                Text(title).style(.heading).accessibilityAddTraits(.isHeader)
                if let text, !text.isEmpty { Text(text).style(.row, isProblem ? Palette.fail : Palette.quiet)
                    .lineLimit(isProblem && !textSize.isAccessibilitySize ? 1 : nil)
                    .minimumScaleFactor(isProblem ? 0.75 : 1) }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var emblem: some View {
        switch picture {
        case .icon(let name, let color): Icon(name, size: 44).foregroundStyle(color)
        default: EmptyView()
        }
    }
}

/// What is there and what comes, side by side. Made for versions, and good for every number that changes.
struct VersionChange: View {
    let old: String
    let new: String
    var labels = (old: String(localized: "You have"), new: String(localized: "New"))

    var body: some View {
        HStack(spacing: 12) {
            side(labels.old, old, Palette.quiet)
            Icon("right", size: 20).foregroundStyle(Palette.faint)
            side(labels.new, new, Palette.ink)
        }
        .softBox()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: String(localized: "%@ %@. %@ %@"), labels.old, old, labels.new, new))
    }

    private func side(_ label: String, _ version: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(version).font(.title3.weight(.semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.footnote).foregroundStyle(Palette.quiet)
        }
        .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Sets something apart on a sheet. Not glass itself, because glass on glass turns muddy.
    func softBox() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .pane(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
