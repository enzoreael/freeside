import SwiftUI

/// Everything about one app: what it is, what is inside, and what can be done with it.
struct AppPage: View {
    @State private var draft: AppItem
    @State private var popup: Popup?
    @State private var gone: Gone?
    @Environment(Device.self) private var device
    @Environment(AppLibrary.self) private var library
    @Environment(SourceLibrary.self) private var sources
    @Environment(LogStore.self) private var log
    @Environment(\.show) private var show
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    /// Opened from a source. That is where people decide, so only there the page has screenshots and the whole description.
    /// Installed apps stay short.
    private let isBrowsing: Bool

    init(app: AppItem, isBrowsing: Bool = false) {
        _draft = State(initialValue: app)
        self.isBrowsing = isBrowsing
    }

    /// Apps from a source are not in the library yet, so the page keeps its own copy.
    private var app: AppItem { library.find(draft) ?? draft }
    private var isSaved: Bool { library.find(draft) != nil }
    private var isFreeside: Bool { app.isFreeside }

    /// The build waiting to be installed, which came from a source and knows
    /// the release notes and details of the new version.
    private var pendingUpdate: AppItem? { library.updateItem(for: app) }

    /// An installed app already uses this Bundle ID. Installing either updates
    /// that Freeside-signed app or warns about a signing-identity conflict.
    private var matchingInstall: AppItem? {
        guard !app.isInstalled else { return nil }
        let id = app.shownBundle
        guard !id.isEmpty else { return nil }
        let original = app.bundle
        return library.installed.first {
            $0.isInstalled && ($0.bundle == id || $0.bundle == original)
                && $0.bundle != Bundle.main.bundleIdentifier
        }
    }

    private var options: Binding<InstallOptions> {
        Binding { app.options } set: { new in
            draft.options = new
            library.set(new, for: draft)
        }
    }

    var body: some View {
        CoverPage(art: app.shownArt, title: app.shownName) { content }
    }

    private var content: some View {
        VStack(spacing: 22) {
            CoverHeader(art: app.shownArt, title: app.shownName) {
                if isSaved || developer == nil {
                    AppNotes(app: app, isOnCover: true)
                } else {
                    Text(developer ?? "").style(.line, Palette.ink.opacity(0.82)).lineLimit(1)
                }
            }

            buttons
            if let match = matchingInstall {
                Note(icon: match.freesideInstalled ? "update" : "info",
                     color: Palette.steel,
                     text: app.installEffect(against: match))
            }
            QuickFacts(facts: facts)

            if isBrowsing, !shots.isEmpty { Shots(addresses: shots, app: app.shownName) }
            if isBrowsing || !app.isInstalled { words }
            news
            if app.isInstalled, app.update == nil,
               let saved = library.rememberedOptions(matching: app), saved.isChanged {
                Note(icon: "check", color: Palette.steel, text: String(localized: "Your install options are saved"), more: saved.settingSummary)
                    .padding(.horizontal, 18)
            }

            GroupCard(title: String(localized: "Info")) {
                if app.isInstalled { fact("apps", String(localized: "Type"), kind) }
                if let developer { fact("developer", String(localized: "Developer"), developer) }
                if !app.build.isEmpty, app.build != app.version { fact("version", String(localized: "Build"), app.build) }
                if let released { fact("clock", String(localized: "Released"), released) }
                if !app.isInstalled, let added = app.added { fact("calendar", String(localized: "Added"), added) }
                if !app.isInstalled { fact("id", String(localized: "Bundle ID"), app.shownBundle, color: Palette.lightSteel, copies: true) }
            }

            if app.isInstalled { identity }
            if app.isInstalled, !isFreeside { filesCard }

            if !app.contents.isEmpty {
                GroupCard(title: String(localized: "Inside")) {
                    ForEach(app.contents, id: \.self) { fact($0.icon, $0.name, $0.kind) }
                }
            }

            removal
        }
        .undoBar(gone) { gone = nil }
    }

    // MARK: Files

    /// See the files an installed app saved, preview images and text, and clear its cache or all of its data.
    private var filesCard: some View {
        VStack(spacing: 10) {
            GroupCard(title: String(localized: "Files")) {
                NavigationLink { AppFilesPage(app: app) } label: {
                    Row(icon: "folder", title: String(localized: "View files"),
                        line: String(localized: "App data and app bundle")) { Chevron() }
                }
                .buttonStyle(Pressable())
                Button { askClear(.cache) } label: {
                    Row(icon: "trash", title: String(localized: "Clear cache"),
                        line: String(localized: "Images and temporary files")) { EmptyView() }
                }
                .buttonStyle(Pressable())
                Button { askClear(.data) } label: {
                    Row(icon: "trash", iconColor: Palette.fail, title: String(localized: "Clear all data"),
                        titleColor: Palette.fail,
                        line: String(localized: "Saved files, settings and login")) { EmptyView() }
                }
                .buttonStyle(Pressable())
            }
            if !device.hasDeviceAccess {
                Note(icon: "access", color: Palette.steel, text: String(localized: "Device Access starts first"))
                    .padding(.horizontal, 18)
            }
        }
    }

    private func askClear(_ mode: AppFiles.ClearMode) {
        guard device.hasDeviceAccess else {
            show(SigningIdentityStatus.current().ready ? .verify : .signing)
            return
        }
        let isCache = mode == .cache
        popup = Popup(
            icon: "trash",
            color: isCache ? Palette.warn : Palette.fail,
            picture: (app.shownArt, app.shownName),
            title: isCache ? String(format: String(localized: "Clear cache of %@?"), app.shownName)
                          : String(format: String(localized: "Clear all data of %@?"), app.shownName),
            text: isCache ? String(localized: "The app is closed first. Cached images and temporary files are downloaded again when needed. Logins and saved data stay")
                          : String(localized: "The app is closed first. Everything the app saved is removed: files, images, settings, cache and login. The app stays installed"),
            detail: app.shownBundle,
            choices: [
                .init(title: isCache ? String(localized: "Clear cache") : String(localized: "Clear all data"),
                      icon: "trash", look: .danger) { clear(mode) }
            ]
        )
    }

    private func clear(_ mode: AppFiles.ClearMode) {
        let bundle = app.bundle
        let name = app.shownName
        let isCache = mode == .cache
        let appPath = app.bundlePath ?? (app.localPath?.hasSuffix(".app") == true ? app.localPath : nil)
        let teamID = app.teamID
        let signedAppID = app.signedAppID
        Task {
            // Stop the app and its extensions first so they cannot rewrite data
            // while it is being cleared.
            if let appPath {
                _ = appPath.withCString { ds_terminate_app_processes($0) }
                try? await Task.sleep(for: .milliseconds(250))
            }
            let resolved = await AppFiles.resolve(bundleID: bundle)
            guard let container = resolved else {
                log.add("Couldn't find the data folder of \(name)", .error)
                popup = .problem(
                    String(format: String(localized: "Couldn't clear %@"),
                           isCache ? String(localized: "cache") : String(localized: "data")),
                    String(localized: "The app's data folder was not found")
                )
                return
            }
            let result = await AppFiles.clear(mode, in: container, bundleID: bundle, appPath: appPath,
                                              teamID: teamID, signedAppID: signedAppID)
            if result.ok {
                log.add("Cleared \(isCache ? "cache" : "data") of \(name)")
                gone = Gone(text: String(format: String(localized: "%@ cleared"), AppFiles.sizeText(result.freed)), isGood: true)
            } else {
                let message = result.firstError
                    ?? (result.containerFound ? String(localized: "Some files could not be removed")
                                              : String(localized: "The app data folder is not there"))
                log.add("Couldn't clear \(isCache ? "cache" : "data") of \(name): \(message)", .error)
                popup = .problem(
                    String(format: String(localized: "Couldn't clear %@"),
                           isCache ? String(localized: "cache") : String(localized: "data")),
                    message
                )
            }
        }
    }

    // MARK: What it is

    /// Before installing it matters where it runs. After that, since when it is here.
    /// When a profile expires is never shown. The user does not want that in Freeside.
    private var facts: [QuickFacts.Fact] {
        var facts: [QuickFacts.Fact] = []
        if !app.version.isEmpty { facts.append(.init(label: String(localized: "Version"), value: app.version)) }
        if let size = app.size ?? pendingUpdate?.size ?? known?.size {
            facts.append(.init(label: String(localized: "Size"), value: size))
        }
        if app.isInstalled, let added = app.added {
            facts.append(.init(label: String(localized: "Added"), value: added))
        } else if let minimum = app.minimum ?? pendingUpdate?.minimum ?? known?.minimum {
            let needs = String(format: String(localized: "iOS %@"), minimum)
            facts.append(.init(label: String(localized: "Needs"), value: needs))
        }
        return facts
    }

    /// What a source on this phone says about the same app. Fills in what an IPA alone cannot tell.
    private var known: SourceApp? {
        sources.about(app.bundle) ?? pendingUpdate.flatMap { sources.about($0.bundle) }
    }
    private var shots: [String] { app.shots.isEmpty ? known?.shots ?? [] : app.shots }
    private var developer: String? { (app.developer ?? pendingUpdate?.developer ?? known?.developer).flatMap { $0.isEmpty ? nil : $0 } }

    private var released: String? {
        guard let text = app.released ?? pendingUpdate?.released ?? known?.date,
              let date = try? Date(String(text.prefix(10)), strategy: .iso8601.year().month().day()) else { return nil }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Straight on the page like the log, because it is for reading.
    @ViewBuilder private var words: some View {
        let tagline = (app.tagline ?? pendingUpdate?.tagline ?? known?.tagline ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let about = (app.about ?? pendingUpdate?.about ?? known?.about ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !tagline.isEmpty || !about.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("About").style(.label, Palette.quiet).accessibilityAddTraits(.isHeader)
                if !tagline.isEmpty {
                    Text(tagline).style(.row).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                }
                if !about.isEmpty, about != tagline { LongText(text: about) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder private var news: some View {
        let isUpdate = app.isInstalled && app.update != nil
        let text = (app.news ?? pendingUpdate?.news ?? known?.news ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if isUpdate || (!app.isInstalled && !text.isEmpty) {
            GroupCard(title: String(localized: "What's new")) {
                VStack(alignment: .leading, spacing: 8) {
                    if let update = app.update, isUpdate {
                        HStack {
                            Text(String(format: String(localized: "Version %@"), update)).style(.row).fontWeight(.medium)
                            Spacer()
                            Text(String(format: String(localized: "You have %@"), app.version)).style(.line, Palette.quiet)
                        }
                    }
                    if !text.isEmpty { LongText(text: text) }
                    if isUpdate, let saved = library.rememberedOptions(matching: app) {
                        Note(icon: "check", color: Palette.steel,
                             text: String(localized: "Your install options stay the same"),
                             more: saved.settingSummary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
            }
        }
    }

    private var identity: some View {
        VStack(spacing: 10) {
            GroupCard(title: String(localized: "Identity")) {
                fact("id", String(localized: "Bundle ID"), app.shownBundle, color: Palette.lightSteel, copies: true)
                if app.signedAppIDMismatch {
                    fact("key", String(localized: "Signed as"), app.signedAppIDShort, color: Palette.warn, copies: true)
                }
                if !effectiveTeam.isEmpty { fact("developer", String(localized: "Team ID"), effectiveTeam, copies: true) }
                if !profile.isEmpty { fact("verified", String(localized: "Profile"), profile, copies: true) }
            }
            if app.signedAppIDMismatch {
                Note(icon: "warning", color: Palette.warn,
                     text: String(localized: "Now Playing and saved passwords may not work because the two IDs differ"),
                     more: mismatchFix)
                    .padding(.horizontal, 18)
                if let profile = profileForMismatch {
                    Pill(title: String(localized: "Use profile App ID and update"), icon: "update", wide: true) {
                        matchProfileAppID(profile)
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }

    /// The explicit profile that belongs to this app and can give it a matching
    /// Bundle ID. Nil for wildcard or unrelated profiles.
    private var profileForMismatch: SigningProfile? {
        guard !isFreeside else { return nil }
        if let profile = SigningProfiles.shared.match(app.bundle), !profile.fitsAnyApp {
            return profile
        }
        if !app.options.profileAppID.isEmpty,
           let profile = SigningProfiles.shared.all.first(where: { $0.appID == app.options.profileAppID }),
           !profile.fitsAnyApp {
            return profile
        }
        return nil
    }

    /// What actually fixes the mismatch: turn on Use profile App ID for the
    /// matching profile and update, or import a profile that belongs to this app.
    private var mismatchFix: String? {
        if isFreeside { return nil }
        if app.options.matchesProfileAppID {
            return String(localized: "Update it so its Bundle ID matches its Signed App ID")
        }
        if profileForMismatch != nil {
            return String(
                localized: "Turn on Use profile App ID in Install options and update it so its Bundle ID matches"
            )
        }
        let profileID = DeviceService.signingProfileAppID()
        if !profileID.isEmpty, !InstallOptions.profileMatches(bundle: app.bundle, profileID: profileID) {
            return String(localized: "Your profile is for another App ID so import a profile for this app")
        }
        return String(localized: "Use profile App ID in Install options fixes this")
    }

    /// Turns on Use profile App ID for this app and runs the data-preserving
    /// replacement under the profile's App ID.
    private func matchProfileAppID(_ profile: SigningProfile) {
        var fixed = app
        fixed.options.matchesProfileAppID = true
        fixed.options.profileAppID = profile.appID
        fixed.replacesBundle = app.installedBundle ?? app.bundle
        library.set(fixed.options, for: app)
        draft = fixed
        show(.run(fixed, .update, isSure: true))
    }

    private var buttons: some View {
        // Never grayed out without device access. The sheet that opens starts it and goes on by itself.
        VStack(spacing: 10) {
            if !app.isInstalled {
                let match = matchingInstall
                let incoming = app.shownVersion.isEmpty ? app.version : app.shownVersion
                let isNewer = match.map { AppLibrary.isNewer(incoming, than: $0.version) } ?? false
                let label = match == nil ? String(localized: "Install")
                    : isNewer ? String(localized: "Update") : String(localized: "Install again")
                Pill(title: label, icon: isNewer ? "update" : "install", wide: true, loud: true) {
                    show(.run(app, isNewer ? .update : .install))
                }
            } else if app.update != nil {
                HStack(spacing: 10) {
                    Pill(title: String(localized: "Open"), icon: "open", wide: true, action: open)
                    Pill(title: String(localized: "Update"), icon: "update", wide: true, loud: true) { show(.run(app, .update)) }
                }
            } else if app.needsAccess, !device.isRunning {
                Pill(title: String(localized: "Start Device Access"), icon: "access", wide: true, loud: true) {
                    show(SigningIdentityStatus.current().ready ? .verify : .signing)
                }
                Pill(title: String(localized: "Open anyway"), wide: true, action: open)
            } else {
                Pill(title: String(localized: "Open"), icon: "open", wide: true, loud: true, action: open)
            }
            if app.hasOpenChanges {
                let hint = app.update == nil
                    ? String(localized: "Install it again from Install options and your changes show up")
                    : String(localized: "Update it and your changes show up")
                Note(icon: "info", color: Palette.steel, text: hint)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 2)
            }
            // An installed app has them at the bottom, next to Uninstall.
            if app.canBeChanged, !app.isInstalled {
                HStack(spacing: 10) {
                    optionsLink
                    if !isSaved {
                        Pill(title: String(localized: "Save"), icon: "library", wide: true) {
                            let added = library.add(app)
                            show(.shared(added))
                        }
                        .accessibilityLabel("Add to library")
                    }
                }
            }
        }
    }

    private var optionsLink: some View {
        NavigationLink { OptionsPage(app: app, options: options) } label: {
            HStack(spacing: 8) {
                Icon("options", size: 20)
                Text(isSaved ? String(localized: "Install options") : String(localized: "Options"))
                    .font(.body.weight(.semibold))
                if app.options.isChanged, !app.isInstalled { Text(app.options.summary).style(.line, Palette.quiet) }
            }
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    /// What can be done with an app that is on the phone: change it or take it off. Side by side at the end of the page.
    private var manage: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if app.canBeChanged { optionsLink }
            Pill(title: String(localized: "Uninstall"), icon: "trash", wide: true, color: Palette.fail) { remove(app) }
        }
    }

    private func remove(_ gone: AppItem) {
        if gone.isInstalled, !device.hasDeviceAccess { return show(.uninstall(gone)) }
        popup = .remove(gone) {
            if gone.isInstalled {
                uninstall(gone)
            } else {
                dismiss()
                library.delete(gone)
            }
        }
    }

    @ViewBuilder private var removal: some View {
        if isFreeside {
            GitHubLink()
        } else if isSaved {
            Group {
                if app.isInstalled { manage } else {
                    QuietButton(title: String(localized: "Delete from library"), icon: "trash",
                                color: Palette.fail) { remove(app) }
                }
            }
            .popup($popup)
            // It went while device access was starting, so there is nothing left to see here.
            .onChange(of: app.isInstalled) { old, new in if old, !new { dismiss() } }
        }
    }

    /// Uninstalls from the page. A failure keeps the page and the app, and says why.
    private func uninstall(_ gone: AppItem) {
        Task {
            let ok = await library.uninstall(gone)
            if ok {
                log.add("Uninstalled \(gone.shownName)")
                dismiss()
            } else {
                log.add("Couldn't uninstall \(gone.shownName)", .error)
                popup = .problem(
                    String(format: String(localized: "Couldn't uninstall %@"), gone.shownName),
                    device.hasDeviceAccess ? Problem.accessFailed.text : Problem.accessStopped.text
                )
            }
        }
    }

    private var effectiveTeam: String {
        if !app.teamID.isEmpty { return app.teamID }
        guard let dot = app.signedAppID.firstIndex(of: ".") else { return app.signedAppID }
        return String(app.signedAppID[..<dot])
    }

    private var kind: String {
        app.freesideInstalled ? String(localized: "Freesided")
            : app.sideloaded ? String(localized: "Sideloaded") : String(localized: "App Store or system")
    }

    /// The part of the profile's name that says something.
    private var profile: String {
        app.profileName.isEmpty ? app.profileUUID : app.profileName.replacing("iOS Team Provisioning Profile: ", with: "")
    }

    /// Opens the installed app through the engine.
    private func open() {
        guard !app.bundle.isEmpty else { return }
        log.add("$ open \(app.shownName)", .command)
        DeviceService.shared.openApp(bundleID: app.bundle)
    }

    /// IDs are long and worth having, so holding the row copies them.
    @ViewBuilder
    private func fact(_ icon: String, _ label: String, _ value: String, color: Color = Palette.quiet, copies: Bool = false) -> some View {
        let row = Row(icon: icon, title: label) { Text(value).style(.line, color).lineLimit(1).truncationMode(.middle) }
            .accessibilityElement(children: .combine)
        if copies {
            row.contextMenu {
                Button(String(format: String(localized: "Copy %@"), label)) { UIPasteboard.general.string = value }
            }
        } else {
            row
        }
    }
}
