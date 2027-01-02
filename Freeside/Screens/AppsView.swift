import SwiftUI

struct AppsView: View {
    enum Shelf: String, CaseIterable {
        case installed = "Installed", saved = "Not installed", updates = "Updates"

        /// What the shelf is called on screen. The raw value stays the ID it is kept under.
        var title: String {
            switch self {
            case .installed: String(localized: "Installed")
            case .saved: String(localized: "Not installed")
            case .updates: String(localized: "Updates")
            }
        }
    }

    /// Which kind of installed app to show.
    enum Filter: String, CaseIterable {
        case sideloadedBoth = "Sideloaded & Freesided"
        case sideloaded = "Sideloaded"
        case freeside = "Freesided"
        case all = "All apps"
        case other = "App Store and system"

        /// What the filter is called on screen. The raw value stays the ID it is kept under.
        var title: String {
            switch self {
            case .sideloadedBoth: String(localized: "Sideloaded & Freesided")
            case .sideloaded: String(localized: "Sideloaded")
            case .freeside: String(localized: "Freesided")
            case .all: String(localized: "All apps")
            case .other: String(localized: "App Store and system")
            }
        }

        /// What the page opens with. The icon is only steel when something else is chosen.
        static let start = Filter.sideloadedBoth

        var icon: String {
            switch self {
            case .sideloadedBoth, .sideloaded: "install"
            case .freeside: "verified"
            case .all: "apps"
            case .other: "more"
            }
        }

        /// Sideloaded covers every app signed with any developer account.
        /// Freesided is the subset Freeside itself signed and installed.
        func shows(_ app: AppItem) -> Bool {
            switch self {
            case .sideloadedBoth: app.sideloaded
            case .sideloaded: app.sideloaded && !app.freesideInstalled
            case .freeside: app.freesideInstalled
            case .all: true
            case .other: !app.sideloaded
            }
        }
    }

    @Environment(AppLibrary.self) private var library
    @Environment(SourceLibrary.self) private var sources
    @Environment(Device.self) private var device
    @Environment(LogStore.self) private var log
    @Environment(\.show) private var show

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var filter = Filter.start
    @State private var popup: Popup?
    /// The card whose button is out.
    @State private var open: String?
    /// The buttons belong to the top of the page. Once it scrolls only its name stays in the bar.
    @State private var isAtTop = true

    private var shelf: Shelf { library.shelf }
    /// Apps in the library have no kind yet, so there is nothing to filter there.
    private var canFilter: Bool { shelf != .saved && !library.installed.isEmpty }

    @State private var search = ""
    /// Only worth its place once there is something to look through.
    private var canSearch: Bool { library.apps.count > 7 }

    private var apps: [AppItem] {
        let all = switch shelf {
        case .installed: library.installed.filter(filter.shows)
        case .saved: library.saved
        case .updates: library.updates.filter(filter.shows)
        }
        guard canSearch, !search.isEmpty else { return all }
        return all.filter { $0.shownName.localizedStandardContains(search) || $0.shownBundle.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if canSearch { SearchBar(prompt: String(localized: "Search your apps"), text: $search) }
            Picker("Show", selection: Bindable(library).shelf) {
                ForEach(Shelf.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .controlSize(.large)

            if shelf == .updates, apps.count > 1, search.isEmpty {
                HStack {
                    Text("\(apps.count) updates").style(.label, Palette.quiet)
                    Spacer()
                    Pill(title: String(localized: "Update all"), loud: true) { show(.updateAll) }
                }
                .padding(.leading, 18)
            }

            // Lazy, because a full iPhone has more than a hundred of them.
            LazyVStack(spacing: 10) {
                ForEach(apps) { app in row(app).contextMenu { shortcuts(app) } }
            }
        }
        .padding(.top, 8)
        .page(String(localized: "Apps"), isTab: true)
        .refreshable {
            await library.reload()
            await sources.refresh()
            library.checkSourceUpdates(sources.sources)
        }
        .scrollDismissesKeyboard(.immediately)
        .onScrollPhaseChange { _, new in if new == .interacting { open = nil } }
        .onChange(of: library.shelf) { open = nil }
        .overlay { if apps.isEmpty { nothing } }
        .animation(Motion.glide, value: apps)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 16 } action: { _, new in
            withAnimation(Motion.quick) { isAtTop = new }
        }
        // A new app is never hidden by an old filter.
        .popup($popup)
        .undoBar(library.gone) { library.gone = nil }
        .onChange(of: library.installed.count) { old, new in
            if new > old, filter == .other || filter == .sideloaded { filter = .sideloadedBoth }
        }
        .toolbar {
            if isAtTop {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if canFilter {
                        Menu {
                            Picker("Filter", selection: $filter.animation(Motion.glide)) {
                                ForEach(Filter.allCases, id: \.self) { Label($0.title, image: "Icons/\($0.icon)") }
                            }
                        } label: {
                            Icon("filter").foregroundStyle(filter == .start ? Palette.ink : Palette.steel)
                        }
                        .accessibilityLabel("Filter")
                        .accessibilityValue(filter.title)
                    }
                    if !library.installed.isEmpty {
                        Button { show(.refreshAll) } label: { Icon("refresh") }.accessibilityLabel("Refresh all")
                    }
                    Button { show(.file) } label: { Icon("plus") }.accessibilityLabel("Add an IPA")
                }
            }
        }
    }

    /// Swiping and then tapping is two steps already, so nothing asks again there.
    /// An uninstall that fails leaves the app where it is and says why.
    private func remove(_ app: AppItem) {
        guard app.isInstalled else {
            withAnimation(Motion.glide) { library.delete(app) }
            return
        }
        // Uninstalling needs device access. The sheet starts it and then goes on by itself.
        if !device.hasDeviceAccess { return show(.uninstall(app)) }
        Task {
            let ok = await library.uninstall(app)
            if ok {
                log.add("Uninstalled \(app.shownName)")
            } else {
                log.add("Couldn't uninstall \(app.shownName)", .error)
                popup = .problem(String(format: String(localized: "Couldn't uninstall %@"), app.shownName),
                                 Problem.accessFailed.text)
            }
        }
    }

    private func askToRemove(_ app: AppItem) {
        // That sheet asks already.
        if app.isInstalled, !device.hasDeviceAccess { return show(.uninstall(app)) }
        popup = .remove(app) { remove(app) }
    }

    /// Holding a card reaches everything without opening the page.
    @ViewBuilder private func shortcuts(_ app: AppItem) -> some View {
        if !app.isInstalled {
            Button { show(.run(app, .install)) } label: { Label("Install", image: "Icons/install") }
        } else if app.update != nil {
            Button { show(.run(app, .update)) } label: { Label("Update", image: "Icons/update") }
        }
        Button { UIPasteboard.general.string = app.shownBundle } label: { Label("Copy Bundle ID", image: "Icons/copy") }
        if !app.isFreeside {
            Button(role: .destructive) { askToRemove(app) } label: {
                Label(app.isInstalled ? String(localized: "Uninstall") : String(localized: "Delete from library"),
                      image: "Icons/trash")
            }
        }
    }

    private var nothing: Nothing {
        if canSearch, !search.isEmpty {
            return Nothing(icon: "search", title: String(localized: "Nothing found"),
                           text: String(localized: "Try another name or bundle ID"))
        }
        // Only blame the filter when it really hides something.
        if canFilter, !(shelf == .updates ? library.updates : library.installed).isEmpty {
            let (title, text) = switch filter {
            case .sideloadedBoth, .sideloaded:
                (String(localized: "No sideloaded apps"), String(localized: "Apps you sideload show up here"))
            case .freeside:
                (String(localized: "No Freesided apps"), String(localized: "Apps you install with Freeside show up here"))
            case .all, .other:
                (String(localized: "Nothing here"), String(localized: "None of your apps match this filter"))
            }
            return Nothing(
                icon: "filter", title: title, text: text,
                button: (String(localized: "Show all apps"), { withAnimation(Motion.glide) { filter = .all } })
            )
        }
        return switch shelf {
        case .installed:
            Nothing(icon: "apps", title: String(localized: "No apps yet"),
                    text: String(localized: "Install one and it shows up here"),
                    button: (String(localized: "Add an IPA"), { show(.file) }))
        case .saved:
            Nothing(icon: "folder", title: String(localized: "Your library is empty"),
                    text: String(localized: "Share an IPA to Freeside and it shows up here"),
                    button: (String(localized: "Add an IPA"), { show(.file) }))
        case .updates:
            Nothing(icon: "check", title: String(localized: "You're all caught up"),
                    text: String(localized: "New versions of your apps show up here"))
        }
    }

    @ViewBuilder
    private func row(_ app: AppItem) -> some View {
        switch shelf {
        case .saved:
            SwipeCard(id: app.id, open: $open, actionTitle: String(localized: "Delete")) { remove(app) } content: { card(app) }
        case .installed:
            if app.isFreeside {
                card(app)
            } else {
                SwipeCard(id: app.id, open: $open, actionTitle: String(localized: "Uninstall")) { remove(app) } content: { card(app) }
            }
        case .updates:
            card(app)
        }
    }

    private func card(_ app: AppItem) -> some View {
        // With very large text the button gets a line of its own.
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            NavigationLink { AppPage(app: app) } label: {
                HStack(spacing: 14) {
                    Artwork(art: app.shownArt, name: app.shownName, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.shownName).style(.row).fontWeight(.medium).lineLimit(1)
                        AppNotes(app: app, showsBundle: app.update == nil)
                        if app.isInstalled, let update = app.update {
                            Text("Version \(update) is out").style(.line, Palette.good).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(Pressable())

            // A button only stands where something needs doing.
            switch shelf {
            case .installed where app.update == nil: EmptyView()
            case .saved: Pill(title: String(localized: "Install")) { show(.run(app, .install)) }
            case .installed, .updates: Pill(title: String(localized: "Update")) { show(.run(app, .update)) }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 18)
        .padding(.vertical, 14)
        .onCard()
    }
}
