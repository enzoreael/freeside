import SwiftUI
import UniformTypeIdentifiers

/// Every tweak on this phone. From here one goes into an app without looking for the file again.
struct TweaksPage: View {
    @Environment(AppLibrary.self) private var library
    @State private var tweaks = TweakFiles.all
    @State private var gone: Gone?
    @State private var isPicking = false
    @State private var popup: Popup?
    /// The card whose button is out.
    @State private var open: String?
    /// The tweak that is going into an app.
    @State private var chosen: String?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !tweaks.isEmpty {
                Text("Tweaks change how an app works. Add one to an app and it goes in when you install it").style(.line, Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                LazyVStack(spacing: 10) {
                    ForEach(tweaks, id: \.self) { tweak in
                        SwipeCard(id: tweak, open: $open, actionTitle: String(localized: "Delete")) { delete(tweak) } content: { card(tweak) }
                            .contextMenu {
                                Button { chosen = tweak } label: { Label("Add to app", image: "Icons/plus") }
                                Button(role: .destructive) { delete(tweak) } label: { Label("Delete", image: "Icons/trash") }
                            }
                    }
                }
            }
        }
        .padding(.top, 8)
        .page(String(localized: "Tweaks"))
        .onScrollPhaseChange { _, new in if new == .interacting { open = nil } }
        .navigationDestination(item: $chosen) { TweakTargets(tweak: $0) }
        .overlay {
            if tweaks.isEmpty {
                Nothing(icon: "tweak", title: String(localized: "No tweaks yet"),
                        text: String(localized: "Add .dylib or .deb files here and put them into your apps"),
                        button: (String(localized: "Add tweaks"), { isPicking = true }))
            }
        }
        .undoBar(gone) { gone = nil }
        .toolbar {
            if !tweaks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isPicking = true } label: { Icon("plus") }.accessibilityLabel("Add tweaks")
                }
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: TweakFiles.types, allowsMultipleSelection: true, onCompletion: add)
        .popup($popup)
    }

    private func card(_ tweak: String) -> some View {
        let users = library.changeable.filter { $0.options.tweaks.contains(tweak) || $0.hasInstalled(tweak) }
        // With very large text the button gets a line of its own.
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            HStack(spacing: 14) {
                Icon("tweak", size: 24).foregroundStyle(Palette.quiet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tweak).style(.row).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(state(of: tweak, in: users)).style(.line, Palette.quiet).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !textSize.isAccessibilitySize { pile(users, tweak) }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 14) {
                // The pictures already say that it is about apps, and a long file name needs the room.
                Pill(title: users.isEmpty ? String(localized: "Add to app") : String(localized: "Add")) { chosen = tweak }
                    .accessibilityLabel("Add \(tweak) to an app")
                if textSize.isAccessibilitySize { pile(users, tweak) }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .onCard()
    }

    @ViewBuilder private func pile(_ users: [AppItem], _ tweak: String) -> some View {
        if !users.isEmpty { AppPile(apps: users, tweak: tweak).transition(.scale(scale: 0.6).combined(with: .opacity)) }
    }

    private func state(of tweak: String, in users: [AppItem]) -> String {
        let inside = users.filter { $0.hasInstalled(tweak) }
        if users.isEmpty { return TweakFiles.size(tweak) ?? "" }
        if inside.isEmpty { return String(localized: "Waits for install") }
        if inside.count < users.count {
            return String(format: String(localized: "%ld of %ld installed"), inside.count, users.count)
        }
        return inside.count == 1
            ? String(format: String(localized: "In %@"), inside[0].shownName)
            : String(format: String(localized: "In %ld apps"), inside.count)
    }

    private func delete(_ tweak: String) {
        guard let restore = TweakFiles.delete(tweak) else { return }
        withAnimation(Motion.glide) {
            tweaks = TweakFiles.all
            gone = Gone(text: String(format: String(localized: "%@ is deleted"), tweak)) {
                restore()
                tweaks = TweakFiles.all
            }
        }
    }

    private func add(_ result: Result<[URL], Error>) {
        var problem: TweakFiles.Problem?
        var added: [String] = []
        if case .success(let urls) = result {
            for url in urls {
                do throws(TweakFiles.Problem) { added.append(try TweakFiles.add(url)) } catch { problem = error }
            }
        } else {
            problem = .unreadable
        }
        withAnimation(Motion.glide) { tweaks = TweakFiles.all }
        if !added.isEmpty {
            let text = added.count == 1
                ? String(format: String(localized: "%@ is saved"), added[0])
                : String(format: String(localized: "%ld tweaks are saved"), added.count)
            gone = Gone(text: text, isGood: true)
        }
        guard let problem else { return }
        // Waits until the picker has gone, or the pop-up would not open.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            popup = problem.popup
        }
    }
}

/// Which app a tweak goes into. Picking one opens its install options with the tweak in them.
private struct TweakTargets: View {
    let tweak: String
    @Environment(AppLibrary.self) private var library
    @Environment(\.show) private var show
    @State private var chosen: AppItem?
    /// It was not in that app before, so the next page says that it is now.
    @State private var isNew = false
    @State private var search = ""

    private var all: [AppItem] { library.changeable }
    private var apps: [AppItem] {
        search.isEmpty ? all : all.filter { $0.shownName.localizedStandardContains(search) || $0.shownBundle.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !all.isEmpty {
                Text("Pick the app that gets \(tweak)").style(.line, Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                if all.count > 7 { SearchBar(prompt: String(localized: "Search your apps"), text: $search) }
                part(String(localized: "Installed"), apps.filter(\.isInstalled))
                part(String(localized: "Not installed"), apps.filter { !$0.isInstalled })
            }
        }
        .padding(.top, 8)
        .page(String(localized: "Add to app"))
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if all.isEmpty {
                Nothing(icon: "apps", title: String(localized: "No apps yet"),
                        text: String(localized: "Add an IPA first and then you can put tweaks into it"),
                        button: (String(localized: "Add an IPA"), { show(.file) }))
            } else if apps.isEmpty {
                Nothing(icon: "search", title: String(localized: "Nothing found"),
                        text: String(localized: "Try another name or bundle ID"))
            }
        }
        .navigationDestination(item: $chosen) { app in
            OptionsPage(app: library.find(app) ?? app, options: Binding { library.find(app)?.options ?? app.options } set: { library.set($0, for: app) },
                        justAdded: isNew ? tweak : nil)
        }
    }

    @ViewBuilder private func part(_ title: String, _ apps: [AppItem]) -> some View {
        if !apps.isEmpty {
            GroupCard(title: title) {
                LazyVStack(spacing: 0) {
                    ForEach(apps) { app in
                        let hasIt = app.options.tweaks.contains(tweak)
                        Button { pick(app) } label: {
                            HStack(spacing: 12) {
                                Artwork(art: app.shownArt, name: app.shownName, size: 40)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.shownName).style(.row).lineLimit(1)
                                    Text(hasIt ? String(localized: "Already has it") : app.shownBundle).style(.line, Palette.quiet).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                if hasIt { Icon("check", size: 20).foregroundStyle(Palette.good) } else { Chevron() }
                            }
                            .padding(.leading, 14)
                            .padding(.trailing, 18)
                            .padding(.vertical, 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(Pressable())
                    }
                }
            }
        }
    }

    private func pick(_ app: AppItem) {
        var options = app.options
        isNew = !options.tweaks.contains(tweak)
        if isNew {
            options.tweaks.append(tweak)
            library.set(options, for: app)
        }
        chosen = library.find(app) ?? app
    }
}

/// The apps a tweak is for, lying over each other like cards. Faded ones still have to be installed.
private struct AppPile: View {
    let apps: [AppItem]
    let tweak: String

    private let size: CGFloat = 30
    /// The real ones first. More than three only count.
    private var shown: [AppItem] { Array(apps.sorted { $0.hasInstalled(tweak) && !$1.hasInstalled(tweak) }.prefix(3)) }

    var body: some View {
        HStack(spacing: -9) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, app in
                Artwork(art: app.shownArt, name: app.shownName, size: size)
                    .opacity(app.hasInstalled(tweak) ? 1 : 0.4)
                    .padding(2)
                    // A rim in the color of the card keeps them apart.
                    .background(Palette.card, in: .rect(cornerRadius: size * 0.235 + 2, style: .continuous))
                    .zIndex(Double(-index))
            }
            if apps.count > shown.count {
                Text("+\(apps.count - shown.count)").font(.footnote.weight(.semibold)).foregroundStyle(Palette.quiet).padding(.leading, 13)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(apps.map(\.shownName).formatted(.list(type: .and)))
    }
}
