import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// What to change about an app before it is signed and installed.
struct OptionsPage: View {
    let app: AppItem
    @Binding var options: InstallOptions
    /// When shown from the post-add install sheet, hand the chosen settings
    /// back to that sheet instead of opening a new root sheet.
    var onInstall: ((AppItem) -> Void)? = nil
    /// A tweak that was put in on the way here, from the Tweaks page.
    var justAdded: String?
    @Environment(AppLibrary.self) private var library
    @Environment(Device.self) private var device
    @Environment(\.show) private var show
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .subheadline) private var noteHeight: CGFloat = 40
    /// One picker for both. With two of them on a page SwiftUI only opens the last one.
    private enum Wanted { case tweak, icon }
    @State private var wanted = Wanted.tweak
    @State private var isPicking = false
    @State private var isPickingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    /// The option being explained, and the switch that belongs to it.
    private struct Explained: Identifiable {
        let info: OptionInfo
        var isOn: Binding<Bool>?
        var id: String { info.id }
    }

    private enum FileProblem {
        case picture, unreadable, notATweak

        var popup: Popup {
            switch self {
            case .picture: .problem(String(localized: "That picture doesn't work"),
                                    String(localized: "Try another one or save it as a PNG or JPEG first"))
            case .unreadable: TweakFiles.Problem.unreadable.popup
            case .notATweak: TweakFiles.Problem.notATweak.popup
            }
        }
    }

    @State private var explained: Explained?
    @State private var popup: Popup?
    @State private var isCreating = false
    @State private var isChoosing = false
    /// The account page lies on top of this one, so going back leads right here.
    @State private var isSigningIn = false
    /// The switch was on while the page is open, so it stays a switch when it is turned off. Nothing changes under the finger.
    @State private var keepsSwitch = false
    /// Says what was just added or taken out.
    @State private var gone: Gone?

    private var typedBundle: String {
        options.bundle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentBundle: String { typedBundle.isEmpty ? app.bundle : typedBundle }
    private let profiles = SigningProfiles.shared
    /// The profile that belongs to this app, if there is one.
    private var profile: SigningProfile? { profiles.match(changed) }
    /// The ID it installs with when it uses its profile. The same before the profile is there.
    private var profileAppID: String { profiles.appID(for: changed) }
    private var profileTeamID: String { profiles.teamID }

    private var bundleLooksValid: Bool {
        let id = currentBundle
        guard !id.isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-")
        guard id.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              id.contains("."), !id.hasPrefix("."), !id.hasSuffix("."), !id.contains("..") else { return false }
        return true
    }

    /// What the app will be called for iOS, or why that is a problem.
    private var idNote: (text: String, color: Color, icon: String) {
        if let blocker {
            let text = String(format: String(localized: "%@ is here already with another certificate so Freeside replaces it and keeps its data"), blocker.shownName)
            return (text, Palette.warn, "warning")
        }
        if canInstall, let there = library.installed(with: changed.shownBundle, except: app) {
            let text = String(format: String(localized: "Takes the place of %@ because both have the same ID"), there.shownName)
            return (text, Palette.warn, "warning")
        }
        if options.matchesProfileAppID {
            if profile?.fitsAnyApp == true {
                return (String(localized: "Your profile fits any app so this changes nothing"), Palette.quiet, "info")
            }
            return (String(format: String(localized: "Installs as %@"), profileAppID), Palette.quiet, "install")
        }
        if !bundleLooksValid {
            return (String(localized: "Use letters and numbers with a dot in between like com.name.app"), Palette.fail, "warning")
        }
        if options.spoofsAppID, profileAppID == app.bundle {
            return (String(localized: "The App ID already fits so Spoof App ID changes nothing"), Palette.warn, "warning")
        }
        return (String(format: String(localized: "Installs as %@"), currentBundle), Palette.quiet, "install")
    }

    /// Has the same ID and another certificate. The sheet that opens asks before anything is lost.
    private var blocker: AppItem? { canInstall ? library.blocker(of: changed) : nil }

    /// With the ID from the profile it does not matter what was typed.
    private var canInstall: Bool { bundleLooksValid || options.matchesProfileAppID }

    var body: some View {
        VStack(spacing: 22) {
            GroupCard(title: String(localized: "App")) {
                icon
                field("name", String(localized: "Name"), $options.name, prompt: app.name)
                field("version", String(localized: "Version"), $options.version,
                      prompt: app.version.isEmpty ? String(localized: "Same as now") : app.version)
                    .keyboardType(.numbersAndPunctuation)
            }

            VStack(spacing: 10) {
                GroupCard(title: String(localized: "Identity")) {
                    bundleField
                    // Off until someone turns it on here.
                    if needsAccount { signInFirst } else {
                        let line = isLocked ? String(localized: "Sign in first") : currentProfile
                        toggle("verified", String(localized: "Use profile App ID"), usesProfile, line: line,
                               lineColor: isLocked ? Palette.steel : fitsApp ? Palette.good : Palette.quiet, info: profileAppIDInfo)
                        if options.matchesProfileAppID, profile != nil, AppleAccount.shared.isSignedIn { chooseAppID }
                    }
                    toggle("key", String(localized: "Spoof App ID"), $options.spoofsAppID, info: spoofAppIDInfo)
                }
                // Always there and two lines high, so the page never jumps.
                let note = idNote
                Note(icon: note.icon, color: note.color, text: note.text)
                    .frame(minHeight: noteHeight, alignment: .top)
                    .padding(.horizontal, 18)
                    .padding(.bottom, -4)
                    .contentTransition(.opacity)
                    .animation(Motion.glide, value: note.text)
            }

            GroupCard(title: String(localized: "Tweaks")) {
                ForEach(options.tweaks, id: \.self) { tweak in
                    let size = TweakFiles.size(tweak)
                    Row(icon: "tweak", title: tweak, line: size ?? String(localized: "The file is gone so add it again"),
                        lineColor: size == nil ? Palette.warn : Palette.quiet) {
                        Button { takeOut(tweak) } label: {
                            Icon("trash", size: 20).foregroundStyle(Palette.quiet).frame(width: 44, height: 44)
                        }
                        .buttonStyle(Pressable())
                        .padding(.trailing, -13)
                        .accessibilityLabel("Remove \(tweak)")
                    }
                }
                HStack(spacing: 0) {
                    addTweaks
                    infoButton(tweakInfo).padding(.trailing, 10)
                }
            }

            GroupCard(title: String(localized: "More")) {
                toggle("extension", String(localized: "Remove extensions"), $options.removesExtensions, info: extensionsInfo)
                toggle("clock", String(localized: "Remove Watch app"), $options.removesWatchApps, info: watchInfo)
                toggle("folder", String(localized: "Show in Files"), $options.sharesFiles, info: filesInfo)
                toggle("older", String(localized: "Allow older iOS"), $options.allowsOlder, info: olderInfo)
                toggle("phone", String(localized: "Allow any device"), $options.removesSupportedDevices, info: devicesInfo)
            }

            VStack(spacing: 8) {
                outcome
                let startsFirst = Need.first(for: device) == .access
                let needsProfile = changed.needsProfile
                let canRun = canInstall && lostTweak == nil
                if startsFirst || needsProfile, canRun { StartsFirst(profile: needsProfile ? changed : nil) }
                if changed.becomesSecondApp, canRun {
                    // The step that comes first goes in front of both buttons, in words of its own.
                    let lead = needsProfile ? String(localized: "Create profile and %@")
                        : startsFirst ? String(localized: "Start and %@") : nil
                    let updates = String(localized: "update current one")
                    let installs = String(localized: "install a second one")
                    VStack(spacing: 6) {
                        Pill(title: lead.map { String(format: $0, updates) } ?? String(localized: "Update current one"),
                             icon: "update", wide: true, loud: true) {
                            run(replacingCurrent: true)
                        }
                        Pill(title: lead.map { String(format: $0, installs) } ?? String(localized: "Install a second one"),
                             icon: "copy", wide: true) {
                            run(replacingCurrent: false)
                        }
                    }
                } else {
                    let action = isUpdate ? String(localized: "update") : String(localized: "install")
                    Pill(title: needsProfile ? String(format: String(localized: "Create profile and %@"), action) : buttonTitle(startsFirst),
                         icon: needsProfile ? "verified" : startsFirst ? "access" : isUpdate ? "update" : "install", wide: true, loud: true) {
                        run(replacingCurrent: false)
                    }
                    .disabled(!canRun)
                }
                if options.isChanged {
                    QuietButton(title: String(localized: "Undo all changes"), icon: "undo") { popup = undoAll }
                }
            }
        }
        .animation(Motion.glide, value: options)
        .animation(Motion.glide, value: profiles.all)
        .onChange(of: options.matchesProfileAppID, initial: true) { _, isOn in if isOn { keepsSwitch = true } }
        .padding(.top, 8)
        .page(String(localized: "Install options"))
        .scrollDismissesKeyboard(.interactively)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: wanted == .icon ? [.image] : TweakFiles.types,
                      allowsMultipleSelection: wanted == .tweak) { result in
            switch wanted {
            case .tweak: addTweaks(result)
            case .icon: addIcon(result)
            }
        }
        .photosPicker(isPresented: $isPickingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await addPhoto(item) }
        }
        #if DEBUG
        // "-explain 0" to "-explain 8" opens an explanation right away.
        // "-creates YES" switches Use profile App ID on, as a tap would.
        .task {
            guard UserDefaults.standard.bool(forKey: "creates") else { return }
            try? await Task.sleep(for: .milliseconds(500))
            usesProfile.wrappedValue = true
        }
        .task {
            guard let number = UserDefaults.standard.string(forKey: "explain").flatMap(Int.init) else { return }
            let all: [Explained] = [
                .init(info: bundleIDInfo), .init(info: profileAppIDInfo, isOn: needsAccount ? nil : usesProfile),
                .init(info: spoofAppIDInfo, isOn: $options.spoofsAppID), .init(info: tweakInfo),
                .init(info: extensionsInfo, isOn: $options.removesExtensions), .init(info: watchInfo, isOn: $options.removesWatchApps),
                .init(info: filesInfo, isOn: $options.sharesFiles), .init(info: olderInfo, isOn: $options.allowsOlder),
                .init(info: devicesInfo, isOn: $options.removesSupportedDevices)
            ]
            if all.indices.contains(number) { explained = all[number] }
        }
        #endif
        .navigationDestination(isPresented: $isSigningIn) { AccountPage(app: changed, hasProfile: useNewProfile) }
        .sheet(isPresented: $isChoosing) { ProfileSheet(app: changed, startsChoosing: true, use: useAppID) }
        .sheet(isPresented: $isCreating, onDismiss: {
            // It has to be set up first. Without a profile the switch goes back.
            if options.matchesProfileAppID, profile == nil { withAnimation(Motion.glide) { options.matchesProfileAppID = false } }
        }) { ProfileSheet(app: changed, use: useAppID) }
        .sheet(item: $explained) { InfoSheet(info: $0.info, isOn: $0.isOn) }
        .popup($popup)
        .undoBar(gone) { gone = nil }
        .task {
            guard let justAdded else { return }
            // Once the page has slid in, or nobody sees it.
            try? await Task.sleep(for: .milliseconds(450))
            say([justAdded])
        }
    }

    private func say(_ added: [String]) {
        guard !added.isEmpty else { return }
        let text = added.count == 1
            ? String(format: String(localized: "%@ is added to %@"), added[0], app.shownName)
            : String(format: String(localized: "%ld tweaks are added to %@"), added.count, app.shownName)
        gone = Gone(text: text, isGood: true) {
            options.tweaks.removeAll { added.contains($0) }
        }
    }

    private func takeOut(_ tweak: String) {
        guard let index = options.tweaks.firstIndex(of: tweak) else { return }
        withAnimation(Motion.glide) { _ = options.tweaks.remove(at: index) }
        gone = Gone(text: String(format: String(localized: "%@ is removed"), tweak)) {
            if !options.tweaks.contains(tweak) { options.tweaks.insert(tweak, at: min(index, options.tweaks.count)) }
        }
    }

    private func pick(_ file: Wanted) {
        wanted = file
        isPicking = true
    }

    /// Waits until the picker has gone, or the pop-up would not open.
    private func report(_ problem: FileProblem) {
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            popup = problem.popup
        }
    }

    private var icon: some View {
        HStack(spacing: 0) {
            Menu {
                Button { isPickingPhoto = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                Button { pick(.icon) } label: { Label("Files", systemImage: "folder") }
            } label: {
                HStack(spacing: 12) {
                    Text("Icon").style(.row)
                    Spacer(minLength: 8)
                    Artwork(art: options.iconPath ?? app.art, name: app.name, size: 40)
                    if options.iconPath == nil { Chevron() }
                }
                .padding(.leading, 50)
                .overlay(alignment: .leading) { Icon("apps", size: 20).foregroundStyle(Palette.quiet).padding(.leading, 18) }
                .padding(.vertical, 7)
                .frame(minHeight: Metrics.row)
                .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .accessibilityLabel("Icon")
            .accessibilityValue(options.iconPath == nil
                                ? String(localized: "Original")
                                : String(localized: "Your own"))
            back(String(localized: "icon"), isShown: options.iconPath != nil, originalIcon).padding(.leading, 2).padding(.trailing, -10)
        }
        .padding(.trailing, 18)
    }

    private func applyIcon(_ name: String) {
        let old = options.icon
        withAnimation(Motion.glide) { options.icon = name }
        if !old.isEmpty, old != name { InstallOptions.deleteIcon(named: old) }
    }

    private func addIcon(_ result: Result<[URL], Error>) {
        switch result {
        case .failure:
            report(.picture)
        case .success(let urls):
            guard let url = urls.first else { return }
            guard let name = InstallOptions.saveIcon(from: url) else {
                report(.picture)
                return
            }
            applyIcon(name)
        }
    }

    private func addPhoto(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let name = InstallOptions.saveIcon(from: data) else {
            report(.picture)
            return
        }
        applyIcon(name)
    }

    /// All that work go in. If some did not, one pop-up says why.
    private func addTweaks(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return report(.unreadable) }
        var problem: FileProblem?
        var added: [String] = []
        for url in urls {
            do throws(TweakFiles.Problem) {
                let name = try TweakFiles.add(url)
                if use(name) { added.append(name) }
            } catch {
                problem = error == .notATweak ? .notATweak : .unreadable
            }
        }
        say(added)
        if let problem { report(problem) }
    }

    /// False when it was in the list already.
    @discardableResult
    private func use(_ tweak: String) -> Bool {
        guard !options.tweaks.contains(tweak) else { return false }
        withAnimation(Motion.glide) { options.tweaks.append(tweak) }
        return true
    }

    /// Straight to the Files app, or first the ones that were added before.
    @ViewBuilder private var addTweaks: some View {
        let old = TweakFiles.all.filter { !options.tweaks.contains($0) }
        let label = HStack(spacing: 12) {
            Icon("plus", size: 20).foregroundStyle(Palette.quiet)
            Text(options.tweaks.isEmpty ? String(localized: "Add tweaks") : String(localized: "Add more")).style(.row)
            Spacer(minLength: 8)
        }
        .padding(.leading, 18)
        .frame(minHeight: Metrics.row)
        .contentShape(.rect)
        if old.isEmpty {
            Button { pick(.tweak) } label: { label }.buttonStyle(Pressable())
        } else {
            Menu {
                Button { pick(.tweak) } label: { Label("Pick from Files", image: "Icons/folder") }
                Section("Used before") {
                    ForEach(old, id: \.self) { tweak in Button { if use(tweak) { say([tweak]) } } label: { Label(tweak, image: "Icons/tweak") } }
                }
            } label: { label }
        }
    }

    // MARK: Ways back, and what is going to happen

    /// Stands behind whatever was changed and brings the original back.
    @ViewBuilder private func back(_ what: String, isShown: Bool, _ action: @escaping () -> Void) -> some View {
        if isShown {
            Button { withAnimation(Motion.glide, action) } label: {
                Icon("undo", size: 22).foregroundStyle(Palette.steel).frame(width: 40, height: 40).contentShape(.rect)
            }
            .buttonStyle(Pressable())
            .transition(.opacity)
            .accessibilityLabel("Back to the original \(what)")
        }
    }

    private func originalIcon() {
        InstallOptions.deleteIcon(named: options.icon)
        options.icon = ""
    }

    private var undoAll: Popup {
        Popup(
            icon: "undo", color: Palette.steel, title: String(localized: "Undo all changes?"),
            text: String(format: String(localized: "%@ goes back to how it came"), app.name),
            choices: [.init(title: String(localized: "Undo all"), look: .danger) {
                withAnimation(Motion.glide) {
                    InstallOptions.deleteIcon(named: options.icon)
                    options = InstallOptions()
                }
            }]
        )
    }

    private func buttonTitle(_ startsFirst: Bool) -> String {
        let title = changed.becomesSecondApp ? String(localized: "Install a second one")
            : isUpdate ? String(localized: "Update")
            : app.isInstalled ? String(localized: "Install again") : String(localized: "Install")
        return startsFirst ? String(format: String(localized: "Start and %@"), title) : title
    }

    /// Starts the install from the options page. With a different Bundle ID
    /// the person chooses whether the installed copy is replaced or kept.
    private func run(replacingCurrent: Bool) {
        var changed = library.find(app) ?? app
        changed.options = options
        changed.replacesBundle = replacingCurrent ? (app.installedBundle ?? app.bundle) : nil
        if let onInstall {
            onInstall(changed)
        } else if replacingCurrent {
            show(.run(changed, .update, isSure: true))
        } else {
            show(.run(changed, isUpdate ? .update : .install, isSure: true))
        }
    }

    /// Says in plain words what the button below does, so nobody has to guess.
    @ViewBuilder private var outcome: some View {
        Group {
            if !canInstall {
                Note(icon: "warning", color: Palette.fail,
                     text: String(localized: "The Bundle ID doesn't work yet"),
                     more: String(localized: "Fix it above or go back to the original"))
            } else if let blocker {
                Note(icon: "info", color: Palette.steel,
                     text: String(format: String(localized: "Freeside keeps the data in %@"), blocker.shownName),
                     more: String(localized: "It backs up the old copy, replaces it and puts everything back"))
            } else if let lostTweak {
                Note(icon: "warning", color: Palette.warn,
                     text: String(format: String(localized: "%@ is missing"), lostTweak),
                     more: String(localized: "Add it again or remove it from the list"))
            } else if changed.becomesSecondApp {
                Note(icon: "copy", color: Palette.steel,
                     text: String(format: String(localized: "%@ is on this iPhone with another Bundle ID"), app.shownName),
                     more: String(localized: "Update the one you have and keep its data, or install a second one next to it"))
            } else if isUpdate, let version = app.update {
                let text = options.isChanged
                    ? String(format: String(localized: "Updates to version %@ with your changes"), version)
                    : String(format: String(localized: "Updates to version %@"), version)
                Note(icon: "update", color: Palette.steel, text: text,
                     more: String(localized: "Everything saved in the app stays"))
            } else if changed.hasOpenChanges {
                Note(icon: "info", color: Palette.steel,
                     text: String(localized: "Install it again and your changes show up"),
                     more: String(localized: "Everything saved in the app stays"))
            } else if options.isChanged {
                Note(icon: "check", color: Palette.steel, text: String(localized: "You changed"), more: options.settingSummary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    /// A newer version is there, so the new version and the changes go in together.
    private var isUpdate: Bool { app.isInstalled && app.update != nil && !changed.becomesSecondApp }

    /// The app as it is going to be.
    private var changed: AppItem {
        var copy = app
        copy.options = options
        return copy
    }

    /// A tweak in the list whose file is not there any more.
    private var lostTweak: String? { options.tweaks.first { TweakFiles.size($0) == nil } }

    /// The App ID that is on the Apple ID already for this app, if there is one.
    private var existingAppID: String? {
        let account = AppleAccount.shared
        guard account.isSignedIn, account.isKnown else { return nil }
        let own = profiles.appID(for: app.bundle)
        return account.appIDs.first { $0.id == app.bundle || $0.id == own }?.id
    }

    /// Signed in, turning it on without a profile opens the setup, and "Not now" turns it off again. Signed out it cannot be
    /// turned on at all, see `needsAccount`.
    private var usesProfile: Binding<Bool> {
        Binding { options.matchesProfileAppID } set: { new in
            // Cannot be turned on without an account. The switch stays off and the way to one opens.
            if new, isLocked { return signIn() }
            options.matchesProfileAppID = new
            // The next time it starts with its own again.
            if !new {
                options.profileAppID = ""
                return
            }
            // An App ID on the Apple ID already is chosen right away. Its
            // profile is fetched without the intro when it is not saved here.
            if let existing = existingAppID { options.profileAppID = existing }
            guard profile == nil else { return }
            // It can be switched on the sheet that explains it too, and that one has to go first.
            let waits = explained != nil
            Task {
                if waits { try? await Task.sleep(for: .milliseconds(450)) }
                // Turned off again in the meantime.
                if options.matchesProfileAppID { isCreating = true }
            }
        }
    }

    /// No account and no profile for this app, so there is nothing to turn on yet.
    private var isLocked: Bool { !AppleAccount.shared.isSignedIn && profile == nil && !options.matchesProfileAppID }

    /// The arrow instead of the switch. Never swapped while the page is open.
    private var needsAccount: Bool { isLocked && !keepsSwitch }

    /// The profile it gets was made for it.
    private var fitsApp: Bool { profile != nil }

    /// The switch can be on the sheet that explains it too, and that one has to go first.
    private func signIn() {
        let waits = explained != nil
        Task {
            if waits { try? await Task.sleep(for: .milliseconds(450)) }
            isSigningIn = true
        }
    }

    /// Signing in was for this switch, so it goes on and the page is there again.
    private func useNewProfile(_ appID: String) {
        useAppID(appID)
        isSigningIn = false
        Task {
            // Once the page is back, or nobody sees it.
            try? await Task.sleep(for: .milliseconds(450))
            gone = Gone(text: String(format: String(localized: "%@ has its profile"), app.shownName), isGood: true)
        }
    }

    /// Its own App ID when it is empty, else one that was on the Apple ID already.
    private func useAppID(_ appID: String) {
        withAnimation(Motion.glide) { (options.matchesProfileAppID, options.profileAppID) = (true, appID) }
    }

    /// Whose App ID it is, when it is not its own.
    private var otherApp: String? {
        options.profileAppID.isEmpty ? nil : AppleAccount.shared.name(of: options.profileAppID) ?? profile?.name
    }

    /// Another App ID from the account can be used instead of its own.
    private var chooseAppID: some View {
        Button { isChoosing = true } label: {
            Row(icon: "id", title: String(localized: "App ID")) {
                HStack(spacing: 6) {
                    Text(otherApp ?? String(localized: "Its own")).style(.row, Palette.quiet)
                    Chevron()
                }
            }
        }
        .buttonStyle(Pressable())
        .accessibilityHint("Lets you use one that is on your Apple ID already")
        .transition(.blurReplace)
    }

    /// Stands in for the switch and leads to signing in.
    private var signInFirst: some View {
        Button { isSigningIn = true } label: {
            HStack(spacing: 12) {
                Icon("verified", size: 20).foregroundStyle(Palette.quiet)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Use profile App ID").style(.row)
                    Text("Sign in first").style(.line, Palette.steel)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Chevron()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .frame(minHeight: Metrics.row)
            .contentShape(.rect)
        }
        .buttonStyle(Pressable())
        .accessibilityHint("Opens your account")
    }

    /// Stands below the switch. Never red: the app installs with any of them.
    private var currentProfile: String {
        if let otherApp { return String(format: String(localized: "Uses the App ID of %@"), otherApp) }
        guard let current = profiles.current(for: app.bundle) else { return String(localized: "No profile yet") }
        if current.fitsAnyApp { return String(localized: "Current profile fits any app") }
        let target = profile == nil ? current.name : name
        return String(format: String(localized: "Current profile is for %@"), target)
    }

    private var bundleField: some View {
        HStack(spacing: 12) {
            Icon("id", size: 20).foregroundStyle(Palette.steel)
            HStack(spacing: 4) {
                Text("Bundle ID").style(.row, Palette.steel).fixedSize()
                infoButton(bundleIDInfo)
            }
            .padding(.trailing, -8)
            TextField("Bundle ID", text: $options.bundle, prompt: Text(app.bundle).foregroundStyle(Palette.faint))
                .style(.line, Palette.lightSteel)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .submitLabel(.done)
                .disabled(options.matchesProfileAppID)
                .opacity(options.matchesProfileAppID ? 0.45 : 1)
            back(String(localized: "Bundle ID"), isShown: !options.bundle.isEmpty) { options.bundle = "" }.padding(.horizontal, -10)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: Metrics.row)
    }

    private func field(_ icon: String, _ title: String, _ text: Binding<String>, prompt: String) -> some View {
        Row(icon: icon, title: title) {
            TextField(title, text: text, prompt: Text(prompt).foregroundStyle(Palette.faint))
                .style(.row)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .submitLabel(.done)
            back(title.lowercased(), isShown: !text.wrappedValue.isEmpty) { text.wrappedValue = "" }.padding(.horizontal, -10)
        }
    }

    private func toggle(_ icon: String, _ title: String, _ isOn: Binding<Bool>, line: String? = nil, lineColor: Color = Palette.quiet, info item: OptionInfo) -> some View {
        HStack(spacing: 12) {
            Icon(icon, size: 20).foregroundStyle(Palette.quiet)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(title).style(.row).fixedSize(horizontal: false, vertical: true)
                    infoButton(item, isOn)
                }
                // The info button is higher than the words, so the line moves up to them.
                if let line {
                    Text(line).style(.line, lineColor).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, textSize.isAccessibilitySize ? 0 : -10).padding(.bottom, 9)
                        .contentTransition(.opacity).animation(Motion.glide, value: line)
                }
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(Palette.steel)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: Metrics.row)
    }

    private func infoButton(_ item: OptionInfo, _ isOn: Binding<Bool>? = nil) -> some View {
        Button { explained = Explained(info: item, isOn: isOn) } label: {
            Icon("info", size: 17)
                .foregroundStyle(Palette.quiet)
                .frame(width: 36, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel("About \(item.title)")
    }

    // MARK: Explanations

    private var name: String { app.shownName }

    private var bundleIDInfo: OptionInfo {
        var lines = [OptionInfo.Line(label: String(localized: "Original"), value: app.bundle)]
        if currentBundle != app.bundle {
            lines.append(.init(label: String(localized: "Yours"), value: currentBundle, color: Palette.lightSteel))
        }
        return OptionInfo(
            icon: "id", title: String(localized: "Bundle ID"),
            text: String(localized: "The name iOS knows an app by. Two apps with the same one can't be installed together"),
            lines: lines,
            helps: String(format: String(localized: "Change it to get a second %@ next to the one you have"), name),
            mind: String(localized: "The second one starts empty and updates on its own")
        )
    }

    private var profileAppIDInfo: OptionInfo {
        let title = String(localized: "Use profile App ID")
        if profile?.fitsAnyApp == true {
            return OptionInfo(icon: "verified", title: title,
                              text: String(localized: "Your profile fits any app and has no ID of its own. You can leave this off"))
        }
        let text = profile == nil
            ? String(format: String(localized: "Gives %@ a profile of its own. It's optional and you set it up with your Apple ID"), name)
            : String(format: String(localized: "Installs %@ with the ID its profile was made for"), name)
        return OptionInfo(
            icon: "verified", title: title, text: text,
            lines: [
                .init(label: String(localized: "Now"), value: app.bundle),
                .init(label: String(localized: "Then"), value: profileAppID, color: Palette.lightSteel)
            ],
            helps: String(localized: "Turn it on if Now Playing or saved passwords don't work"),
            mind: String(format: String(localized: "%@ starts empty if you already have it under the other ID"), name)
        )
    }

    private var spoofAppIDInfo: OptionInfo {
        let team = profileTeamID.isEmpty ? "" : "\(profileTeamID)."
        return OptionInfo(
            icon: "key", title: String(localized: "Spoof App ID"),
            text: String(format: String(localized: "Lets %@ believe it still has its original ID"), name),
            lines: [
                .init(label: String(format: String(localized: "%@ sees"), name), value: team + app.bundle, color: Palette.lightSteel),
                .init(label: String(localized: "iOS sees"), value: team + (options.matchesProfileAppID ? profileAppID : currentBundle))
            ],
            helps: String(format: String(localized: "Turn it on if %@ closes or complains when you open it"), name),
            mind: String(localized: "Only the app itself is fooled so some iOS features may still not work")
        )
    }

    private var tweakInfo: OptionInfo {
        OptionInfo(
            icon: "tweak", title: String(localized: "Tweaks"),
            text: String(format: String(localized: "Small add-ons that change how %@ works. They go in when it installs"), name),
            helps: String(localized: "Pick .dylib or .deb files from the Files app. The ones you used before are kept so you can add them again"),
            mind: String(localized: "Substrate and ElleKit aren't included so tweaks that need them won't work")
        )
    }

    private var extensionsInfo: OptionInfo {
        OptionInfo(
            icon: "extension", title: String(localized: "Remove extensions"),
            text: String(format: String(localized: "Takes out widgets and share buttons and other extras that come with %@"), name),
            helps: String(format: String(localized: "Turn it on if you don't use them or %@ won't install"), name),
            mind: String(localized: "Widgets you placed on the Home Screen disappear")
        )
    }

    private var watchInfo: OptionInfo {
        OptionInfo(
            icon: "clock", title: String(localized: "Remove Watch app"),
            text: String(format: String(localized: "Takes out the Apple Watch part of %@"), name),
            helps: String(localized: "Turn it on to save space if you don't need it on your watch")
        )
    }

    private var filesInfo: OptionInfo {
        OptionInfo(
            icon: "folder", title: String(localized: "Show in Files"),
            text: String(format: String(localized: "Gives %@ a folder in the Files app under On My iPhone"), name),
            helps: String(localized: "Turn it on to move files in and out or to back them up")
        )
    }

    private var olderInfo: OptionInfo {
        OptionInfo(
            icon: "older", title: String(localized: "Allow older iOS"),
            text: String(format: String(localized: "Lets %@ install on iOS 15 and later"), name),
            helps: String(localized: "Turn it on if it says your iOS is too old"),
            mind: String(localized: "It may close by itself if it really needs something newer")
        )
    }

    private var devicesInfo: OptionInfo {
        OptionInfo(
            icon: "phone", title: String(localized: "Allow any device"),
            text: String(format: String(localized: "Lets %@ install even if it was made for other iPhones or iPads"), name),
            helps: String(localized: "Turn it on if it says it doesn't fit your iPhone"),
            mind: String(localized: "Things your iPhone doesn't have still won't work")
        )
    }
}
