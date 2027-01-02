import SwiftUI

/// Your sources, and a search through everything in them.
struct SourcesView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(AppLibrary.self) private var apps
    @Environment(\.show) private var show
    @State private var search = ""
    /// The source whose button is out.
    @State private var open: String?
    @State private var popup: Popup?

    private var found: [SourceApp] {
        library.sources.flatMap(\.apps).filter {
            $0.name.localizedStandardContains(search) || ($0.developer ?? "").localizedStandardContains(search)
        }
    }

    var body: some View {
        Group {
            if library.sources.isEmpty {
                EmptyView().page(String(localized: "Sources"), isTab: true).overlay {
                    Nothing(
                        icon: "sources", title: String(localized: "No sources yet"),
                        text: String(localized: "A source is a list of apps you can install right from here"),
                        button: (String(localized: "Add a source"), { show(.addSource) })
                    )
                }
            } else {
                VStack(spacing: 18) {
                    SearchBar(prompt: String(localized: "Search all apps"), text: $search)
                    if search.isEmpty { sources } else { results }
                }
                    .padding(.top, 8)
                    .page(String(localized: "Sources"), isTab: true)
                    .overlay {
                        if !search.isEmpty, found.isEmpty {
                            Nothing(icon: "search", title: String(localized: "Nothing found"),
                                    text: String(localized: "Try another name or add a source that has it"))
                        }
                    }
                    .refreshable {
                        await library.refresh()
                        apps.checkSourceUpdates(library.sources)
                    }
                    .scrollDismissesKeyboard(.immediately)
                    .onScrollPhaseChange { _, new in if new == .interacting { open = nil } }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { show(.addSource) } label: { Icon("plus") }.accessibilityLabel("Add a source")
            }
        }
        .popup($popup)
        .undoBar(library.gone) { library.gone = nil }
        .navigationDestination(for: Source.self) { SourcePage(address: $0.address) }
    }

    /// The newest apps out of all sources. At most two of each, and the same name only once, so it stays a mix.
    private var latest: [SourceApp] {
        var names: Set<String> = []
        return library.sources
            .flatMap { source in
                var own: Set<String> = []
                return source.apps.filter { !($0.date ?? "").isEmpty }
                    .sorted { ($0.date ?? "").prefix(10) > ($1.date ?? "").prefix(10) }
                    .filter { own.insert($0.name).inserted }
                    .prefix(2)
            }
            .sorted { ($0.date ?? "").prefix(10) > ($1.date ?? "").prefix(10) }
            .filter { names.insert($0.name).inserted }
            .prefix(6).map(\.self)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 26) {
            // One calm card, so the apps below are in sight without scrolling.
            VStack(spacing: 0) {
                ForEach(library.sources) { source in
                    let state = library.state(of: source)
                    SwipeCard(id: source.address, open: $open, actionTitle: String(localized: "Remove"), radius: 18) {
                        withAnimation(Motion.glide) { library.remove(source) }
                    } content: {
                    NavigationLink(value: source) {
                        HStack(spacing: 12) {
                            Artwork(art: source.art, name: source.name, size: 38)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(source.name).style(.row).lineLimit(1).minimumScaleFactor(0.8)
                                Text(state.text).style(.line, state.isGood ? Palette.quiet : Palette.warn).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Chevron()
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 18)
                        .padding(.vertical, 7)
                        .frame(minHeight: 56)
                        .contentShape(.rect)
                    }
                    .buttonStyle(Pressable())
                    }
                    .padding(.trailing, open == source.address ? 6 : 0)
                    .contextMenu {
                        Button { UIPasteboard.general.string = source.address } label: { Label("Copy link", image: "Icons/copy") }
                        Button(role: .destructive) {
                            popup = .remove(source) { withAnimation(Motion.glide) { library.remove(source) } }
                        } label: { Label("Remove", image: "Icons/trash") }
                    }
                }
            }
            .padding(.vertical, 5)
            .onCard()
            .clipShape(.rect(cornerRadius: Metrics.card, style: .continuous))

            if !latest.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Latest updates").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                    ForEach(latest) { SourceAppRow(app: $0) }
                }
            }
        }
        .padding(.top, 4)
    }

    private var results: some View {
        LazyVStack(spacing: 4) {
            ForEach(Array(found.enumerated()), id: \.offset) { SourceAppRow(app: $0.element) }
        }
    }
}

struct SourceAppRow: View {
    let app: SourceApp
    @Environment(AppLibrary.self) private var library
    @Environment(\.show) private var show

    var body: some View {
        HStack(spacing: 0) {
            NavigationLink { AppPage(app: AppItem(app), isBrowsing: true) } label: {
                ArtRow(art: app.art, title: app.name, line: app.tagline.flatMap { $0.isEmpty ? nil : $0 } ?? app.line) { EmptyView() }
            }
            .buttonStyle(Pressable())
            if library.isInstalled(app) {
                Text("Installed").style(.line, Palette.faint).padding(.trailing, 6)
            } else {
                Pill(title: String(localized: "Install")) { show(.run(AppItem(app), .install)) }
            }
        }
    }
}

/// One source and its apps.
private struct SourcePage: View {
    let address: String
    @Environment(SourceLibrary.self) private var library
    @Environment(AppLibrary.self) private var apps
    @Environment(\.dismiss) private var dismiss
    @State private var popup: Popup?

    var body: some View {
        if let source = library.sources.first(where: { $0.address == address }) {
            CoverPage(art: source.art, title: source.name) {
                VStack(alignment: .leading, spacing: 22) {
                    CoverHeader(art: source.art, title: source.name) {
                        let state = library.state(of: source)
                        Text(state.text).style(.line, state.isGood ? Palette.ink.opacity(0.82) : Palette.warn)
                        if source.readAt != .distantPast {
                            Text("Checked \(source.readAt.formatted(.relative(presentation: .named)))").style(.line, Palette.ink.opacity(0.6))
                        }
                    }
                    if let about = source.about, !about.isEmpty { LongText(text: about) }
                    if source.apps.isEmpty, source.readAt != .distantPast {
                        Nothing(icon: "apps", title: String(localized: "No apps in here"),
                                text: String(localized: "This source is empty right now")).padding(.top, 120)
                    }
                    LazyVStack(spacing: 4) {
                        ForEach(Array(source.apps.enumerated()), id: \.offset) { SourceAppRow(app: $0.element) }
                    }
                }
            }
            .refreshable {
                await library.refresh()
                apps.checkSourceUpdates(library.sources)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        popup = .remove(source) {
                            dismiss()
                            library.remove(source)
                        }
                    } label: { Icon("trash") }.accessibilityLabel("Remove source")
                }
            }
            .popup($popup)
        }
    }
}
