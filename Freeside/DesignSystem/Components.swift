import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Icons

/// Solar icons, the set Stellar uses.
struct Icon: View {
    let name: String
    var size: CGFloat = 22

    init(_ name: String, size: CGFloat = 22) {
        self.name = name
        self.size = size
    }

    var body: some View {
        if name == "apple" {
            // Apple's own drawing comes with iOS. Uncut, or the leaf would lose its tip.
            Image(systemName: "apple.logo").resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            Image("Icons/\(name)").resizable().scaledToFit().frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.235, style: .continuous)).accessibilityHidden(true)
        }
    }
}

/// An app's or a source's own picture. `art` is "asset:name" for the samples, a web address, or a file on the phone.
/// Whatever has no picture, or one that cannot be read, gets a tile with its first letter. It is never left blank.
struct Artwork: View {
    let art: String?
    var name: String?
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let art, art.hasPrefix("asset:") {
                Image("Art/\(art.dropFirst(6))").resizable().scaledToFill()
            } else if let address = Self.address(art) {
                LoadedPicture(address: address, name: name, size: size).id(address)
            } else {
                LetterTile(name: name, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.235, style: .continuous))
        .hairline(size * 0.235)
        .accessibilityHidden(true)
    }

    static func address(_ art: String?) -> URL? {
        guard let art, !art.isEmpty else { return nil }
        if art.hasPrefix(InstallOptions.extractedIconPrefix) {
            guard let url = InstallOptions.extractedIconURL(named: String(art.dropFirst(InstallOptions.extractedIconPrefix.count))) else { return nil }
            return url
        }
        return art.hasPrefix("/") ? URL(filePath: art) : URL(string: art)
    }
}

/// Quiet while it loads, then the picture, or the letter when there is none.
private struct LoadedPicture: View {
    let address: URL
    let name: String?
    let size: CGFloat
    @State private var picture: UIImage?
    @State private var isMissing = false

    var body: some View {
        ZStack {
            if let picture = picture ?? Pictures.find(address) {
                Image(uiImage: picture).resizable().scaledToFill()
            } else if isMissing {
                LetterTile(name: name, size: size)
            } else {
                Palette.raised
            }
        }
        .task {
            let found = await Pictures.load(address)
            // Scrolled away. It starts over when it comes back.
            if found == nil, Task.isCancelled { return }
            withAnimation(Motion.quick) { (picture, isMissing) = (found, found == nil) }
        }
    }
}

/// Stands in for a picture: the first letter on steel, or the swallow when there is no name either.
private struct LetterTile: View {
    let name: String?
    let size: CGFloat

    private var letter: String? { name?.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } }

    var body: some View {
        LinearGradient(colors: [Color(hex: 0x3A5F96), Color(hex: 0x16294A)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                if let letter {
                    Text(letter).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(Palette.ink)
                } else {
                    Bird().fill(Palette.ink).frame(width: size * 0.66, height: size * 0.66)
                }
            }
    }
}

// MARK: - Buttons

struct Pressable: ButtonStyle {
    /// Shows no touch, while a list moves under the finger.
    var isCalm = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .opacity(configuration.isPressed && !isCalm ? 0.6 : 1)
            .animation(Motion.quick, value: configuration.isPressed && !isCalm)
    }
}

extension EnvironmentValues {
    /// Sheets are glass, and a glass button on glass cannot be seen. There the second button is a pane.
    @Entry var isOnSheet = false
}

/// The second button on a sheet: a light pane with a rim, the same as the boxes there.
private struct PaneButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 15)
            .padding(.horizontal, 20)
            .pane(in: Capsule(), strength: configuration.isPressed ? 0.16 : 0.09)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

extension View {
    /// A light pane with a rim that catches the light at the top. For what lies on the glass of a sheet.
    func pane(in shape: some InsettableShape, strength: Double = 0.07) -> some View {
        background(.white.opacity(strength), in: shape)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
    }
}

/// Glass buttons. `loud` is for the one thing to do.
struct Pill: View {
    let title: String
    var icon: String?
    var wide = false
    var loud = false
    /// What a loud one is filled with.
    var tint = Palette.ink
    /// The words and the icon of a quiet one. Red for what takes something away.
    var color = Palette.ink
    /// Something runs because of it. It keeps its look and only stops listening.
    var isBusy = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isOnSheet) private var isOnSheet

    var body: some View {
        let button = Button { if !isBusy { action() } } label: {
            HStack(spacing: 8) {
                if isBusy { ProgressView().controlSize(.small).tint(loud ? Palette.onInk : color) } else if let icon { Icon(icon, size: 20) }
                Text(title).font(wide ? .body.weight(.semibold) : .subheadline.weight(.semibold))
            }
                .foregroundStyle(!isEnabled ? Palette.faint : loud ? Palette.onInk : color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: wide ? .infinity : nil)
        }
        .controlSize(wide ? .large : .small)
        .buttonBorderShape(.capsule)

        if loud {
            button.buttonStyle(.glassProminent).tint(tint)
        } else if isOnSheet, wide {
            button.buttonStyle(PaneButton())
        } else {
            button.buttonStyle(.glass)
        }
    }
}

/// Freeside is open source. Put the address of the repository here.
struct GitHubLink: View {
    static let address = URL(string: "https://github.com/enzoreael/freeside")!
    static let report = URL(string: "https://github.com/enzoreael/freeside/issues/new")!

    var body: some View {
        Link(destination: Self.address) {
            Icon("github", size: 28).foregroundStyle(Palette.quiet).frame(width: 52, height: 52).contentShape(.rect)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel("Freeside on GitHub")
    }
}


/// A finger moving sideways. SwiftUI's own drag gesture took every touch on a card, so the list could not be scrolled.
/// This one only begins when the finger clearly goes sideways and leaves everything else to the list.
private struct SideSwipe: UIGestureRecognizerRepresentable {
    let isOpen: Bool
    let changed: (CGFloat) -> Void
    let ended: (_ moved: CGFloat, _ speed: CGFloat) -> Void

    final class Judge: NSObject, UIGestureRecognizerDelegate {
        var isOpen = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let speed = (recognizer as? UIPanGestureRecognizer)?.velocity(in: recognizer.view) else { return false }
            return abs(speed.x) > abs(speed.y) * 1.5 && (isOpen || speed.x < 0)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Judge { Judge() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.isOpen = isOpen }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let moved = pan.translation(in: pan.view).x
        switch pan.state {
        case .changed: changed(moved)
        case .ended, .cancelled, .failed: ended(moved, pan.velocity(in: pan.view).x)
        default: break
        }
    }
}

/// Slides left and a red button comes out on the right. One tap on it and it is done, without asking again.
/// Only one is open at a time, and it closes when the list scrolls.
struct SwipeCard<Content: View>: View {
    let id: String
    /// The one that is open, shared by the whole list.
    @Binding var open: String?
    let actionTitle: String
    var radius = Metrics.card
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var offset: CGFloat = 0

    private let width: CGFloat = 86
    private var reveal: CGFloat { width + 8 }
    private var isOpen: Bool { open == id }
    /// 0 closed, 1 when the button is out.
    private var shown: CGFloat { min(1, max(0, -offset / reveal)) }

    var body: some View {
        content
            // An open card closes on the first tap and does not go anywhere yet.
            // Has to move along with the card, or it lies over the button behind it.
            .overlay { if isOpen { Color.clear.contentShape(.rect).onTapGesture { open = nil } } }
            .offset(x: offset)
            .gesture(SideSwipe(isOpen: isOpen) { moved in
                let place = (isOpen ? -reveal : 0) + moved
                // Gives way a little beyond the button.
                offset = place > 0 ? 0 : place < -reveal ? -reveal + (place + reveal) * 0.2 : place
            } ended: { moved, speed in
                let stays = isOpen ? moved < 30 && speed < 300 : moved < -36 || speed < -500
                open = stays ? id : isOpen ? nil : open
                settle(stays)
            })
            .background(alignment: .trailing) { button }
            .onChange(of: isOpen) { _, new in settle(new) }
            .sensoryFeedback(.selection, trigger: isOpen) { _, new in new }
            // VoiceOver cannot swipe the card, so it gets the button as an action.
            .accessibilityAction(named: actionTitle, action)
    }

    private var button: some View {
        Button {
            open = nil
            action()
        } label: {
            VStack(spacing: 3) {
                Icon("trash", size: 20)
                Text(actionTitle).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Palette.onInk)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .glassEffect(.regular.tint(Palette.fail).interactive(), in: .rect(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(Pressable())
        .scaleEffect(0.6 + 0.4 * shown, anchor: .trailing)
        .opacity(shown)
        .allowsHitTesting(isOpen)
        .accessibilityHidden(true)
    }

    private func settle(_ isOpen: Bool) {
        withAnimation(.smooth(duration: 0.32, extraBounce: 0.08)) { offset = isOpen ? -reveal : 0 }
    }
}

// MARK: - Notes

/// A short remark that belongs to what stands above it. One line, and a quieter one if needed.
struct Note: View {
    let icon: String
    var color: Color = Palette.quiet
    let text: String
    var more: String?
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 17

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Icon(icon, size: iconSize).foregroundStyle(color)
                .alignmentGuide(.firstTextBaseline) { $0.height * 0.84 }
            VStack(alignment: .leading, spacing: 2) {
                Text(text).style(.line, color == Palette.steel ? Palette.quiet : color)
                if let more { Text(more).style(.line, Palette.faint) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// A barely visible edge, so black pictures keep their shape on the black page.
    func hairline(_ radius: CGFloat) -> some View {
        overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.7) }
    }
}

// MARK: - Rows

extension EnvironmentValues {
    /// Home fits more on one screen with lower rows.
    @Entry var rowHeight: CGFloat = Metrics.row
}

/// A named group of rows on one sheet of glass.
struct GroupCard<Content: View>: View {
    var title: String?
    var isGlass = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).style(.label, Palette.quiet).padding(.leading, 18).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }
                .padding(.vertical, 5)
                .onCard(isGlass: isGlass)
        }
    }
}

/// A label, at most one short line, and what stands at the end.
struct Row<Trailing: View>: View {
    var icon: String?
    var iconColor: Color = Palette.quiet
    let title: String
    var titleColor: Color = Palette.ink
    var line: String?
    var lineColor: Color = Palette.quiet
    @ViewBuilder var trailing: Trailing
    @Environment(\.rowHeight) private var rowHeight

    var body: some View {
        HStack(spacing: 12) {
            if let icon { Icon(icon, size: 20).foregroundStyle(iconColor) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).style(.row, titleColor)
                if let line { Text(line).style(.line, lineColor) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .frame(minHeight: rowHeight)
        .contentShape(.rect)
    }
}

extension Row where Trailing == Text {
    init(icon: String? = nil, title: String, value: String) {
        self.init(icon: icon, title: title, trailing: { Text(value).font(.body).foregroundStyle(Palette.quiet) })
    }
}

/// A label and how that thing is doing.
struct StatusRow: View {
    /// `more` leads somewhere, so it only goes on rows that open something.
    enum Sign { case check, warning, failed, spinner, more, none }

    var icon: String?
    let title: String
    let value: String
    var color: Color = Palette.quiet
    var sign: Sign = .none
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Very large text gets a line each instead of broken words.
        Group {
            if textSize.isAccessibilitySize {
                Row(icon: icon, title: title, line: value, lineColor: color) { signView }
            } else {
                Row(icon: icon, title: title) {
                    HStack(spacing: 8) {
                        Text(value).style(.line, color)
                        signView
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    @ViewBuilder private var signView: some View {
        switch sign {
        case .check: Icon("check", size: 20).foregroundStyle(color)
        case .warning: Icon("warning", size: 18).foregroundStyle(color)
        case .failed: Icon("failed", size: 20).foregroundStyle(Palette.fail)
        case .spinner: ProgressView().controlSize(.small)
        case .more: Icon("right", size: 18).foregroundStyle(color)
        case .none: EmptyView()
        }
    }
}

/// The current iOS version, green when it is supported and red when it is not.
struct CompatibilityRow: View {
    let version: String
    let supported: Bool

    var body: some View {
        StatusRow(icon: "phone", title: "Compatibility", value: "iOS \(version)",
                  color: supported ? Palette.good : Palette.fail, sign: supported ? .check : .failed)
            .accessibilityValue("iOS \(version) \(supported ? "supported" : "not supported")")
    }
}

/// What stands under an app's name. An app is one or the other: sideloaded apps say so in blue
/// before the bundle ID, and apps that need device access say so while it is not running.
struct AppNotes: View {
    let app: AppItem
    /// Brighter, for standing on a cover.
    var isOnCover = false
    /// Off where a button leaves no room for it.
    var showsBundle = true
    @Environment(Device.self) private var device
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 15

    private var hasBundle: Bool { showsBundle && !textSize.isAccessibilitySize }

    private var blue: Color { isOnCover ? Palette.lightSteel : Palette.steel }
    private var plain: Color { isOnCover ? Palette.ink.opacity(0.82) : Palette.quiet }

    var body: some View {
        if app.isInstalled, app.freesideInstalled {
            // Freeside's own installs: the swallow and the word Freesided.
            HStack(spacing: 5) {
                Bird().fill(Palette.good).frame(width: iconSize + 3, height: iconSize + 3)
                Text("Freesided").foregroundStyle(Palette.good).minimumScaleFactor(0.7)
                if hasBundle { Text("(\(app.shownBundle))").foregroundStyle(plain).minimumScaleFactor(0.85).layoutPriority(-1) }
            }
            .font(TextStyle.line.font).lineLimit(1).truncationMode(.middle)
        } else if app.isInstalled, app.sideloaded {
            note("install", blue) {
                Text("Sideloaded").foregroundStyle(blue).minimumScaleFactor(0.7)
                if hasBundle { Text("(\(app.shownBundle))").foregroundStyle(plain).minimumScaleFactor(0.85).layoutPriority(-1) }
            }
        } else {
            Text(app.shownBundle).style(.line, plain).lineLimit(1).truncationMode(.middle)
            if app.isInstalled, app.needsAccess, !device.isRunning {
                note("warning", Palette.warn) { Text("Device access isn't running").foregroundStyle(Palette.warn) }
            }
        }
    }

    private func note(_ icon: String, _ color: Color, @ViewBuilder text: () -> some View) -> some View {
        HStack(spacing: 5) {
            Icon(icon, size: iconSize).foregroundStyle(color)
            text().font(TextStyle.line.font).lineLimit(1).truncationMode(.middle)
        }
    }
}

struct Chevron: View {
    var body: some View { Icon("right", size: 18).foregroundStyle(Palette.faint) }
}

/// A plain row about an app, with its icon at the front.
struct AppRow<Trailing: View>: View {
    let art: String?
    /// For the letter when there is no icon.
    let name: String
    let title: String
    var titleColor: Color = Palette.ink
    let line: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Artwork(art: art, name: name, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).style(.row, titleColor)
                Text(line).style(.line, Palette.quiet).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(minHeight: Metrics.row)
        .contentShape(.rect)
    }
}

/// An app or a source in a list: its picture, its name, one line, and one thing at the end.
struct ArtRow<Trailing: View>: View {
    let art: String?
    let title: String
    let line: String
    var lineColor: Color = Palette.quiet
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Artwork(art: art, name: title)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).style(.row).fontWeight(.medium).lineLimit(1)
                Text(line).style(.line, lineColor).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 66)
        .contentShape(.rect)
    }
}

// MARK: - Search

/// Search at the top of a page. It scrolls away with the page. The system's own keeps the large title
/// in the bar while scrolling, on top of what is in the list.
struct SearchBar: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Icon("search", size: 19).foregroundStyle(Palette.quiet)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Palette.faint))
                .style(.row)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Icon("close", size: 18).foregroundStyle(Palette.quiet).frame(width: 36, height: 44) }
                    .buttonStyle(Pressable())
                    .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, text.isEmpty ? 16 : 6)
        .frame(minHeight: 46)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

// MARK: - Nothing here

/// Stands in the middle of a page that has nothing in it: an icon, what is up, and what to do about it.
struct Nothing: View {
    let icon: String
    let title: String
    let text: String
    var button: (title: String, action: () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Icon(icon, size: 52).foregroundStyle(Palette.quiet)
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
                .padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
            Text(text).style(.line, Palette.quiet).padding(.top, 4)
            if let button { Pill(title: button.title, action: button.action).padding(.top, 20) }
        }
        .multilineTextAlignment(.center)
        // A minimum keeps wrapped text readable even when the parent offers
        // no width, such as an overlay on an empty ScrollView.
        .frame(minWidth: 240, maxWidth: 280)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }
}

// MARK: - Pages

extension View {
    /// Content of a page. On a tab the large title glides to the middle. Pages that were opened from another one,
    /// and pages in a sheet, have it in the middle from the start.
    @ViewBuilder func page(_ title: String, isTab: Bool = false) -> some View {
        let page =
        padding(.horizontal, Metrics.margin)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .inScroll()
            .blursAtTop()
        if isTab {
            page.glidingTitle(title)
        } else {
            page.navigationTitle(title).toolbarTitleDisplayMode(.inline)
        }
    }

    func inScroll() -> some View {
        ScrollView { self }.scrollIndicators(.hidden).background(Palette.page, ignoresSafeAreaEdges: .all)
    }
}

extension View {
    /// Scrolled content melts into the black page before it reaches the bar or the clock, so no edge ever cuts it.
    func fadesIntoPage(_ edge: VerticalEdge, isOn: Bool = true) -> some View {
        scrollEdgeEffectHidden(true, for: edge == .top ? .top : .bottom)
            .overlay(alignment: edge == .top ? .top : .bottom) {
                LinearGradient(
                    colors: [Palette.page, Palette.page.opacity(0)],
                    startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top
                )
                .frame(height: 36)
                .background(alignment: edge == .top ? .top : .bottom) {
                    Color.clear.frame(height: 0).background(Palette.page, ignoresSafeAreaEdges: edge == .top ? .top : .bottom)
                }
                .opacity(isOn ? 1 : 0)
                .animation(Motion.quick, value: isOn)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

/// The page's name comes to the middle of the bar once it has scrolled off the page, the way large titles do.
private struct TitleOnScroll: ViewModifier {
    let title: String
    let distance: CGFloat
    /// How far a cover needs to scroll until it has faded. The blur waits for it.
    let coverFade: CGFloat
    @State private var isPast = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { [distance] in $0.contentOffset.y + $0.contentInsets.top > distance } action: { isPast = $1 }
            .blursAtTop(after: coverFade)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(.headline).foregroundStyle(Palette.ink).lineLimit(1)
                        .opacity(isPast ? 1 : 0)
                        .offset(y: isPast ? 0 : 12)
                        .animation(Motion.glide, value: isPast)
                        .accessibilityHidden(!isPast)
                }
            }
    }
}

extension View {
    func titleOnScroll(_ title: String, after distance: CGFloat, coverFade: CGFloat = 0) -> some View {
        modifier(TitleOnScroll(title: title, distance: distance, coverFade: coverFade))
    }
}

/// What a sheet is made of: real glass with a rim, tinted so dark that only a hint of the page comes through.
/// Clear glass took on the colors behind it and hid its own buttons.
private struct SheetGlass: View {
    static let radius: CGFloat = 40
    /// The progress on the edge, when the sheet shows one.
    var line: SheetLine?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        Color.clear
            .glassEffect(.regular.tint(Palette.sheet.opacity(0.66)), in: shape)
            // The light on the upper edge. It fades out before the lower corners.
            .overlay {
                shape.strokeBorder(
                    LinearGradient(stops: [
                        .init(color: .white.opacity(0.34), location: 0), .init(color: .white.opacity(0.10), location: 0.16),
                        .init(color: .white.opacity(0), location: 0.6)
                    ], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
            .overlay { if let line { SheetEdge(line: line, radius: Self.radius).transition(.opacity) } }
            .animation(Motion.glide, value: line == nil)
            .ignoresSafeArea()
    }
}

/// iOS does not animate a new height of a sheet, it jumps there in one frame. So every height on the way is set.
private struct GlidingHeight: ViewModifier, Animatable {
    var height: CGFloat
    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View { content.presentationDetents([.height(height)]) }
}

/// A sheet exactly as high as what is in it.
struct FittedSheet<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 320
    @State private var isOpen = false
    @State private var line: SheetLine?
    /// On a sheet iOS takes the end of a slow scroll for a tap on the button where it began.
    @State private var isMoving = false

    var body: some View {
        ScrollView {
            content
                .allowsHitTesting(!isMoving)
                .padding(.horizontal, 24)
                .padding(.top, 30)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                    // The first height is simply there. Every other one is a change people see.
                    guard isOpen else { return height = new }
                    withAnimation(.smooth(duration: 0.38)) { height = new }
                }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            isOpen = true
        }
        .onScrollPhaseChange { _, phase in isMoving = phase != .idle }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .modifier(GlidingHeight(height: height))
        .environment(\.isOnSheet, true)
        .presentationCornerRadius(SheetGlass.radius)
        .onPreferenceChange(SheetLine.Key.self) { line = $0 }
        .presentationBackground { SheetGlass(line: line).background { KeepsStill() } }
        .presentationDragIndicator(.hidden)
    }
}

/// A list on a sheet that never gets tall. It shows five rows and a bit of the next one, which fades out, and scrolls inside.
/// A short one is just as high as its rows.
struct ShortList<Item: Identifiable, Line: View>: View {
    let items: [Item]
    /// Is in sight when the list opens.
    var start: Item.ID?
    let pick: (Item) -> Void
    @ViewBuilder let row: (Item) -> Line

    private let limit = 5
    private let fade: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 53
    /// All rows together, once they are there.
    @State private var height: CGFloat?
    /// How far it can still go up and down, from 0 to 1. The fade comes and goes with it.
    @State private var above: CGFloat = 0
    @State private var below: CGFloat = 1
    /// On a sheet iOS takes the end of a slow scroll for a tap on the row where it began, so nothing can be tapped until it rests.
    @State private var isMoving = false

    private var isLong: Bool { items.count > limit }

    /// Gets lighter without a corner anywhere, so no line shows.
    private func edge(_ amount: CGFloat) -> LinearGradient {
        LinearGradient(stops: (0...10).map { step in
            let place = Double(step) / 10
            return .init(color: .black.opacity(1 - amount * FadingBlur.strength(at: place, from: 0) * 0.92), location: place)
        }, startPoint: .top, endPoint: .bottom)
    }
    private var shown: CGFloat {
        let all = height ?? rowHeight * CGFloat(items.count) + 8
        return isLong ? all / CGFloat(items.count) * (CGFloat(limit) + 0.5) : all
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        Button { if !isMoving { pick(item) } } label: { row(item) }
                            .buttonStyle(Pressable(isCalm: isMoving))
                            .id(item.id)
                    }
                }
                    .padding(.vertical, 4)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGSize.self) { space in
                // Width stands for what is above, height for what is below.
                CGSize(width: min(max(space.contentOffset.y / 30, 0), 1),
                       height: min(max((space.contentSize.height - space.containerSize.height - space.contentOffset.y) / 30, 0), 1))
            } action: { _, new in (above, below) = (new.width, new.height) }
            .onScrollPhaseChange { _, phase in isMoving = phase != .idle }
            .onAppear { if isLong, let start { reader.scrollTo(start, anchor: .center) } }
        }
        .frame(height: shown)
        // Soft like the top of the pages: it blurs first and then fades out.
        .overlay(alignment: .top) { if isLong { FadingBlur(radius: 1.2 * above).frame(height: fade).allowsHitTesting(false) } }
        .overlay(alignment: .bottom) { if isLong { FadingBlur(radius: 1.2 * below, isBelow: true).frame(height: fade).allowsHitTesting(false) } }
        .mask {
            VStack(spacing: 0) {
                edge(isLong ? above : 0).frame(height: fade)
                Color.black
                edge(isLong ? below : 0).scaleEffect(y: -1).frame(height: fade)
            }
        }
    }
}

// MARK: - Document Picker

/// UIKit-backed document picker (`asCopy: true`) replacing SwiftUI `.fileImporter`,
/// which can fail silently or lose file access inside nested sheets on iOS 27.
private struct DocumentPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        controller.allowsMultipleSelection = allowsMultipleSelection
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onPick = onPick
        context.coordinator.onCancel = onCancel
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onPick: ([URL]) -> Void
        var onCancel: () -> Void

        init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

extension View {
    /// Presents a UIKit document picker returning one copied local URL, matching `.fileImporter`'s single-file signature.
    func documentImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        onCompletion: @escaping (Result<URL, Error>) -> Void
    ) -> some View {
        documentImporter(
            isPresented: isPresented,
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let first = urls.first else { return }
                onCompletion(.success(first))
            case .failure(let error):
                onCompletion(.failure(error))
            }
        }
    }

    /// Presents a UIKit document picker returning copied local URLs, matching `.fileImporter`'s multi-file signature.
    func documentImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool,
        onCompletion: @escaping (Result<[URL], Error>) -> Void
    ) -> some View {
        background {
            Color.clear
                .sheet(isPresented: isPresented) {
                    DocumentPicker(
                        contentTypes: allowedContentTypes,
                        allowsMultipleSelection: allowsMultipleSelection,
                        onPick: { urls in
                            isPresented.wrappedValue = false
                            guard !urls.isEmpty else { return }
                            onCompletion(.success(urls))
                        },
                        onCancel: {
                            isPresented.wrappedValue = false
                        }
                    )
                    .ignoresSafeArea()
                }
        }
    }
}
