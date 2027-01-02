import SwiftUI

/// Pictures of the app in a row that runs past the edges. Tapping one opens it large.
struct Shots: View {
    let addresses: [String]
    let app: String
    @State private var opened: Opened?

    private struct Opened: Identifiable { let id: Int }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(addresses.enumerated()), id: \.offset) { index, address in
                    Button { opened = Opened(id: index) } label: { Shot(address: address) }
                        .buttonStyle(Pressable())
                        .accessibilityLabel(L("Screenshot %lld of %lld", index + 1, addresses.count))
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Metrics.margin, for: .scrollContent)
        .padding(.horizontal, -Metrics.margin)
        .fullScreenCover(item: $opened) { ShotViewer(addresses: addresses, app: app, page: $0.id) }
    }
}

/// One picture at the height of the row, as wide as it needs. Gone when it cannot be loaded.
private struct Shot: View {
    let address: String
    @State private var picture: UIImage?
    @State private var isMissing = false
    private let height: CGFloat = 340

    private var shape: CGFloat { picture.map { $0.size.width / max($0.size.height, 1) } ?? 0.46 }

    var body: some View {
        if !isMissing {
            ZStack {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else {
                    Palette.raised
                }
            }
            .frame(width: min(height * shape, 320), height: min(height, 320 / shape))
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .hairline(18)
            .task {
                guard picture == nil, let url = Artwork.address(address) else { return }
                let found = await Pictures.load(url, size: 1100)
                if found == nil, Task.isCancelled { return }
                withAnimation(Motion.quick) { (picture, isMissing) = (found, found == nil) }
            }
        }
    }
}

/// The pictures one by one on black.
private struct ShotViewer: View {
    let addresses: [String]
    let app: String
    @State var page: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ForEach(Array(addresses.enumerated()), id: \.offset) { index, address in
                    LargeShot(address: address).tag(index)
                        .accessibilityLabel(L("Screenshot %lld of %lld", index + 1, addresses.count))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: addresses.count > 1 ? .always : .never))
            .background(Palette.page, ignoresSafeAreaEdges: .all)
            .navigationTitle(app)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct LargeShot: View {
    let address: String
    @State private var picture: UIImage?
    @State private var isMissing = false

    var body: some View {
        ZStack {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 22, style: .continuous))
            } else if isMissing {
                Text("This picture can't be loaded").style(.line, Palette.quiet)
            } else {
                ProgressView()
            }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.bottom, 52)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let found = if let url = Artwork.address(address) { await Pictures.load(url, size: 2400) } else { UIImage?.none }
            if found == nil, Task.isCancelled { return }
            (picture, isMissing) = (found, found == nil)
        }
    }
}

/// Text somebody else wrote. The first lines, and the rest when asked for.
struct LongText: View {
    let text: String
    var color: Color = Palette.quiet
    var lines = 4
    @State private var isOpen = false
    @State private var full: CGFloat = 0
    @State private var short: CGFloat = 0

    /// Links and bold text work. Headline signs and list stars from Markdown do not show.
    private var clean: AttributedString {
        let plain = text.replacing("\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                var line = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") { line = String(line.drop { $0 == "#" || $0 == " " }) }
                if line.hasPrefix("* ") || line.hasPrefix("- ") { line = "• " + line.dropFirst(2) }
                return line
            }
            .joined(separator: "\n")
            .replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: plain, options: options)) ?? AttributedString(plain)
    }

    var body: some View {
        let words = Text(clean).font(TextStyle.line.font)
        VStack(alignment: .leading, spacing: 6) {
            words
                .foregroundStyle(color)
                .tint(Palette.lightSteel)
                .lineLimit(isOpen ? nil : lines)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !isOpen { short = $0 } }
                .background(alignment: .top) {
                    words.fixedSize(horizontal: false, vertical: true).hidden().accessibilityHidden(true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { full = $0 }
                }
            if full > short + 1 {
                Button(LocalizedStringKey(isOpen ? "Less" : "More")) { withAnimation(Motion.glide) { isOpen.toggle() } }
                    .font(TextStyle.line.font.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .buttonStyle(Pressable())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The three things people look for first, side by side. One under the other when the text is very large.
struct QuickFacts: View {
    struct Fact: Identifiable {
        let label: String
        let value: String
        var color: Color = Palette.ink
        var id: String { label }
    }

    let facts: [Fact]
    /// Only under a cover. On a plain page it stays flat like every other card.
    var isGlass = true
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if facts.isEmpty {
            EmptyView()
        } else if textSize.isAccessibilitySize {
            GroupCard { ForEach(facts) { fact in Row(title: fact.label) { Text(LocalizedStringKey(fact.value)).style(.line, fact.color) } } }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ForEach(facts) { fact in
                    VStack(spacing: 3) {
                        Text(LocalizedStringKey(fact.value)).font(.body.weight(.semibold)).foregroundStyle(fact.color)
                            .lineLimit(1).minimumScaleFactor(0.65)
                        Text(LocalizedStringKey(fact.label)).font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(LocalizedStringKey(fact.label))
                    .accessibilityValue(fact.value)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .onCard(isGlass: isGlass)
        }
    }
}
