import SwiftUI
import UniformTypeIdentifiers

/// Add an IPA to the library, then install or update it.
///
/// Whatever is missing for that is asked for first, and then it goes on by itself.
struct InstallSheet: View {
    private enum Step {
        case pick
        case added(AppItem)
        case need(Need, Work)
        /// Another app has its ID and iOS does not let it be replaced.
        case taken(AppItem, by: AppItem, Work)
        /// This app has no profile yet. It is created first.
        case profile(AppItem, Work, isSure: Bool)
        case access(Work)
        case run(Work)
        case refreshAll
    }

    /// One app, every update, or an uninstall.
    private enum Work {
        case app(AppItem, Job), updates([AppItem]), uninstall(AppItem)

        /// What happens once device access runs: "Dune installs".
        var coming: String {
            switch self {
            case .app(let app, let job):
                String(format: job == .install ? String(localized: "%@ installs") : String(localized: "%@ updates"),
                       app.shownName)
            case .updates: String(localized: "Your apps update")
            case .uninstall(let app): String(format: String(localized: "%@ is uninstalled"), app.shownName)
            }
        }

        /// The first app that has to get its profile. With several updates they come one after the other.
        var withoutProfile: AppItem? {
            switch self {
            case .app(let app, _): app.needsProfile ? app : nil
            case .updates(let apps): apps.first(where: \.needsProfile)
            case .uninstall: nil
            }
        }
    }

    /// Opens over this sheet and comes back to it.
    private enum Extra: Identifiable, Hashable {
        case options(AppItem), signing
        var id: Self { self }
    }

    @State private var step: Step
    @State private var extra: Extra?
    @State private var runs = 0
    @State private var files: [AppItem] = []
    @State private var isPickingFile = false
    @State private var popup: Popup?
    /// Goes on the way, because iOS does not update it by itself.
    @State private var replaced: AppItem?
    /// The app whose update failed last, so fixing its options leads to it.
    @State private var failedUpdateApp: AppItem?
    @Environment(AppLibrary.self) private var library
    @Environment(SourceLibrary.self) private var sources
    @Environment(Device.self) private var device
    @Environment(LogStore.self) private var log
    @Environment(\.dismiss) private var dismiss

    init(start: Sheet, device: Device, updates: [AppItem], library: AppLibrary) {
        let step: Step = switch start {
        case .shared(let app): .added(app)
        case .run(let app, let job, let isSure): Self.next(.app(app, job), device, library, isSure: isSure)
        // Only opened when something is missing.
        case .uninstall(let app): .need(Need.first(for: device) ?? .access, .uninstall(app))
        case .updateAll: Self.next(.updates(updates), device, library)
        case .refreshAll: .refreshAll
        case .file, .addSource, .verify, .signing: .pick
        }
        _step = State(initialValue: step)
    }

    private static func next(_ work: Work, _ device: Device, _ library: AppLibrary, replacing: AppItem? = nil, isSure: Bool = false) -> Step {
        var work = work
        // It cannot work, so it does not even begin.
        switch work {
        case .app(let app, _):
            if let blocker = library.blocker(of: app), blocker.id != replacing?.id { return .taken(app, by: blocker, work) }
        case .updates(let apps):
            // The others do not have to wait for it.
            let free = apps.filter { library.blocker(of: $0) == nil }
            if free.isEmpty, let app = apps.first, let blocker = library.blocker(of: app) { return .taken(app, by: blocker, .app(app, .update)) }
            work = .updates(free)
        case .uninstall: break
        }
        let need = Need.first(for: device)
        // Before device access, because profiles work without it.
        if need == nil || need == .access, let app = work.withoutProfile { return .profile(app, work, isSure: isSure) }
        return switch need {
        case .access where isSure: .access(work)
        case let need?: .need(need, work)
        case nil: .run(work)
        }
    }

    /// Goes on with the first thing that is still missing, or starts. Whoever gets here has said yes already, so device
    /// access starts without asking again. Only when it was just started and still is not there it asks, or it would go round
    /// in circles.
    private func go(_ work: Work, afterAccess: Bool = false) {
        if case .uninstall(let app) = work, Need.first(for: device) == nil {
            Task {
                let ok = await library.uninstall(app)
                if ok {
                    log.add("Uninstalled \(app.shownName)")
                    dismiss()
                } else {
                    log.add("Couldn't uninstall \(app.shownName)", .error)
                    popup = Popup(
                        title: String(format: String(localized: "Couldn't uninstall %@"), app.shownName),
                        text: Problem.accessFailed.text,
                        choices: [.init(title: String(localized: "OK")) { dismiss() }],
                        cancel: nil
                    )
                }
            }
            return
        }
        runs += 1
        let fresh: Work = switch work {
        case .app(let app, let job): .app(preservingReplace(app), job)
        case .updates(let apps): .updates(apps.map { library.find($0) ?? $0 })
        case .uninstall: work
        }
        withAnimation(Motion.glide) { step = Self.next(fresh, device, library, replacing: replaced, isSure: !afterAccess) }
    }

    var body: some View {
        FittedSheet {
            switch step {
            case .pick: pick.transition(.blurReplace)
            case .added(let app):
                // The same question as later, so it is only asked once.
                if let mine = library.find(app), let blocker = library.blocker(of: mine) {
                    TakenID(app: mine, blocker: blocker, openOptions: { extra = .options(mine) }, addSecond: { installSecond(mine) },
                            replace: { replace(blocker, .app(mine, mine.update == nil ? .install : .update)) }) { dismiss() }
                        .transition(.blurReplace)
                } else { added(app).transition(.blurReplace) }
            case .need(let need, let work): needs(need, work).transition(.blurReplace)
            case .taken(let app, let blocker, let work):
                TakenID(app: app, blocker: blocker, addSecond: { installSecond(app) }, replace: { replace(blocker, work) }) { dismiss() }
                    .transition(.blurReplace)
            case .profile(let app, let work, let isSure):
                ProfileFlow(app: app, waiting: work.coming,
                            next: device.hasDeviceAccess ? nil : String(localized: "Device access starts now"),
                            isSure: isSure, without: SigningProfiles.shared.all.isEmpty ? nil : { goWithout(app, work) },
                            openSigning: { extra = .signing }, use: { choose($0, for: app) }) { go(work) }
                    .id(app.id)
                    .transition(.blurReplace)
            case .access(let work):
                AccessRun(waiting: work.coming, then: { go(work, afterAccess: true) }, restarting: { remember(work) }).transition(.blurReplace)
            case .run(.app(let app, let job)): run(app, job).id(runs).transition(.blurReplace)
            case .run(.updates(let apps)): updateAll(apps).id(runs).transition(.blurReplace)
            case .run(.uninstall): EmptyView()
            case .refreshAll: refreshAll
            }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.ipa]) { result in
            handleImport(result)
        }
        .sheet(item: $extra, onDismiss: goOnAfterExtra) { extra in
            NavigationStack {
                switch extra {
                case .signing:
                    SigningIdentityPage().toolbar { done }
                case .options(let app):
                    OptionsPage(app: app, options: optionsBinding(for: app), onInstall: { changed in
                        self.extra = nil
                        go(.app(changed, jobForOptionsInstall(changed)))
                    })
                    .toolbar { done }
                }
            }
            .presentationDragIndicator(.visible)
        }
        .popup($popup)
        .task {
            if case .pick = step { files = await Self.localIPAs() }
        }
    }

    /// Keeps the transient replace marker when refreshing from the library.
    private func preservingReplace(_ app: AppItem) -> AppItem {
        var fresh = library.find(app) ?? app
        fresh.replacesBundle = app.replacesBundle
        return fresh
    }

    private func installSecond(_ app: AppItem) {
        let second = library.asSecond(app)
        if library.find(app) == nil { library.add(app) }
        library.set(second.options, for: app)
        go(.app(second, .install))
    }

    /// The old one is replaced while the new one installs. The engine backs up
    /// its data, removes the old copy, installs the new one and restores it.
    private func replace(_ blocker: AppItem, _ work: Work) {
        replaced = blocker
        go(work)
    }

    /// Another App ID than its own was chosen for it.
    private func choose(_ appID: String, for app: AppItem) {
        guard !appID.isEmpty || !app.options.profileAppID.isEmpty else { return }
        if library.find(app) == nil { library.add(app) }
        library.use(true, profileOf: app, appID: appID)
    }

    /// The profile is optional. The app installs as it always did.
    private func goWithout(_ app: AppItem, _ work: Work) {
        var plain = app
        (plain.options.matchesProfileAppID, plain.options.profileAppID) = (false, "")
        library.set(plain.options, for: app)
        switch work {
        case .app(_, let job): go(.app(plain, job))
        case .updates(let apps): go(.updates(apps.map { $0.id == app.id ? plain : $0 }))
        case .uninstall: break
        }
    }

    /// Home goes on with it after the restart.
    private func remember(_ work: Work) {
        guard case .app(let app, let job) = work else { return }
        // Straight from a source it is not in the library yet, and would be gone after the restart.
        if library.find(app) == nil { library.add(app) }
        library.waiting = .init(app: app.id, job: job)
    }

    private func setUpSigning(for work: Work) {
        step = .need(.signing, work)
        extra = .signing
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { extra = nil } }
    }

    private func goOnAfterExtra() {
        if case .need(.signing, let work) = step, SigningIdentityStatus.current().ready {
            go(work)
            return
        }
        // Pull settings changed in Options into the work that is still on screen.
        switch step {
        case .run(.app(let app, let job)):
            if let fresh = library.find(app) { step = .run(.app(fresh, job)) }
        case .need(let need, .app(let app, let job)):
            if let fresh = library.find(app) { step = .need(need, .app(fresh, job)) }
        case .access(.app(let app, let job)):
            if let fresh = library.find(app) { step = .access(.app(fresh, job)) }
        case .profile(let app, .app(_, let job), let isSure):
            if let fresh = library.find(app) { step = Self.next(.app(fresh, job), device, library, replacing: replaced, isSure: isSure) }
        default:
            break
        }
    }

    /// Installing with options is an update when a different version of the
    /// app is already on the phone, and a plain install otherwise.
    private func jobForOptionsInstall(_ app: AppItem) -> Job {
        if app.replacesBundle != nil { return .update }
        if app.isInstalled {
            // A new Bundle ID makes a second app, even when the first has an update waiting.
            if app.becomesSecondApp { return .install }
            return app.update != nil ? .update : .install
        }
        guard let installed = library.installed.first(where: { $0.bundle == app.shownBundle || $0.bundle == app.bundle }) else {
            return .install
        }
        let incoming = app.shownVersion.isEmpty ? app.version : app.shownVersion
        let differs = incoming != installed.version && (!incoming.isEmpty && !installed.version.isEmpty)
        return differs ? .update : .install
    }

    private func optionsBinding(for app: AppItem) -> Binding<InstallOptions> {
        Binding {
            library.find(app)?.options ?? library.rememberedOptions(for: app.bundle) ?? app.options
        } set: { new in
            library.set(new, for: app)
        }
    }

    // MARK: Into the library

    private var pick: some View {
        VStack(spacing: 18) {
            SheetHeader(title: String(localized: "Add an IPA"), text: String(localized: "It goes to your library first"))
            if !files.isEmpty {
                VStack(spacing: 0) {
                    ForEach(files) { file in
                        Button { add(file) } label: {
                            ArtRow(art: file.art, title: file.fileName, line: pickLine(file)) {
                                Icon("plus", size: 20).foregroundStyle(Palette.quiet)
                            }
                        }
                        .buttonStyle(Pressable())
                    }
                }
            } else {
                Note(icon: "folder", text: String(localized: "IPAs in Files or shared to Freeside show up here"))
                    .softBox()
            }
            VStack(spacing: 4) {
                Pill(title: String(localized: "Browse files"), icon: "folder", wide: true, loud: files.isEmpty) {
                    isPickingFile = true
                }
                QuietButton(title: String(localized: "Cancel")) { dismiss() }
            }
        }
    }

    private func pickLine(_ file: AppItem) -> String {
        [file.version.isEmpty ? nil : String(format: String(localized: "Version %@"), file.version), file.size]
            .compactMap(\.self).joined(separator: " · ")
    }

    private func add(_ file: AppItem) {
        let added = library.add(file)
        withAnimation(Motion.glide) { step = .added(added) }
    }

    private func added(_ stored: AppItem) -> some View {
        let app = library.find(stored) ?? stored
        // One button does both, so nobody has to go to Home and come back.
        let need = Need.first(for: device)
        let incoming = stored.shownVersion.isEmpty ? stored.version : stored.shownVersion
        let match = library.installed.first {
            ($0.bundle == stored.shownBundle || $0.bundle == stored.bundle)
                && $0.bundle != Bundle.main.bundleIdentifier
        }
        let comparison: (title: String, text: String, button: String, job: Job, change: (old: String, new: String)?)
        if let match {
            if stored.version.isEmpty || match.version.isEmpty {
                comparison = (String(format: String(localized: "%@ is already installed"), match.shownName),
                              String(localized: "The version of this copy isn't known"), String(localized: "Install again"),
                              .install, nil)
            } else if AppLibrary.isNewer(incoming, than: match.version) {
                comparison = (String(format: String(localized: "Update %@?"), match.shownName),
                              String(localized: "Everything saved in the app stays"),
                              String(localized: "Update"), .update, (match.version, incoming))
            } else if AppLibrary.isNewer(match.version, than: incoming) {
                comparison = (String(format: String(localized: "Go back to an older %@?"), match.shownName),
                              String(localized: "It may not open what the newer one saved"),
                              String(localized: "Go back"), .update, (match.version, incoming))
            } else {
                comparison = (String(format: String(localized: "%@ is already installed"), match.shownName),
                              String(localized: "This is the same version"), String(localized: "Install again"),
                              .install, nil)
            }
        } else {
            comparison = (String(format: String(localized: "%@ is in your library"), app.shownName), facts(app),
                          String(localized: "Install"), .install, nil)
        }
        return VStack(spacing: 24) {
            header(app, comparison.title, comparison.text)
            if let change = comparison.change {
                VersionChange(old: change.old, new: change.new)
            }
            if let match, !match.freesideInstalled {
                Note(icon: "info", color: Palette.steel,
                     text: String(localized: "It was installed another way. Freeside will put its own copy in its place and keep its data."))
                    .softBox()
            }
            if app.options.isChanged {
                Note(icon: "check", color: Palette.steel,
                     text: String(localized: "Uses your options from last time"), more: app.options.settingSummary)
                    .softBox()
            }
            VStack(spacing: 8) {
                if need == .access {
                    StartsFirst()
                    Pill(title: String(format: String(localized: "Start and %@"), Self.verb(comparison.job)),
                         icon: "access", wide: true, loud: true) {
                        start(.app(app, comparison.job))
                    }
                } else if need == .signing {
                    StartsFirst(text: String(localized: "Freeside needs your certificate first"))
                    Pill(title: String(localized: "Set Up Signing"), icon: "key", wide: true, loud: true) {
                        setUpSigning(for: .app(app, comparison.job))
                    }
                } else {
                    Pill(title: comparison.button, icon: comparison.job == .update ? "update" : "install",
                         wide: true, loud: true) {
                        go(.app(app, comparison.job))
                    }
                }
                Pill(title: String(localized: "Install options"), icon: "options", wide: true) { extra = .options(app) }
                QuietButton(title: String(localized: "Later")) { dismiss() }
            }
        }
        .animation(Motion.glide, value: app.options)
    }

    private func start(_ work: Work) { withAnimation(Motion.glide) { step = .access(work) } }

    private func facts(_ app: AppItem) -> String {
        [app.shownVersion.isEmpty ? nil : String(format: String(localized: "Version %@"), app.shownVersion), app.size]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// The same place and size as in the progress that follows, with the outline still empty.
    private func header(_ app: AppItem, _ title: String, _ text: String) -> some View {
        RunHeader(title: title, line: text, detail: app.shownBundle) {
            RunEmblem(art: app.shownArt, name: app.shownName, pace: .empty, state: .running)
        }
    }

    @ViewBuilder private func heading(_ work: Work, _ title: String, _ text: String) -> some View {
        switch work {
        case .app(let app, _), .uninstall(let app): header(app, title, text)
        case .updates(let apps): SheetHeader(picture: .apps(apps.map { ($0.shownArt, $0.shownName) }), title: title, text: text)
        }
    }

    // MARK: First things first

    /// The action word a sentence about this job uses, in the language it is shown in.
    private static func verb(_ job: Job) -> String {
        switch job {
        case .install: String(localized: "install")
        case .update: String(localized: "update")
        case .refresh: String(localized: "refresh")
        }
    }

    private func needs(_ need: Need, _ work: Work) -> some View {
        let (app, verb): (AppItem?, String) = switch work {
        case .app(let app, let job): (app, Self.verb(job))
        case .updates: (nil, String(localized: "update"))
        case .uninstall(let app): (app, String(localized: "uninstall"))
        }
        let isUninstall = if case .uninstall = work { true } else { false }
        let name = app?.shownName ?? String(localized: "Your apps")
        let certificateLine = app == nil
            ? String(format: String(localized: "%@ need your certificate to run on this iPhone"), name)
            : String(format: String(localized: "%@ needs your certificate to run on this iPhone"), name)
        return VStack(spacing: 24) {
            switch need {
            case .signing:
                heading(work, String(localized: "Set up signing first"), isUninstall
                        ? String(format: String(localized: "Freeside needs your certificate to uninstall %@"), name)
                        : certificateLine)
                choices(String(localized: "Set Up Signing")) { extra = .signing }
            case .access where isUninstall:
                heading(work, String(format: String(localized: "Uninstall %@?"), name), app?.freesideInstalled == true
                    ? String(localized: "Everything saved in the app goes too. The IPA stays in your library")
                    : String(localized: "Everything saved in the app goes too"))
                VStack(spacing: 8) {
                    StartsFirst()
                    Pill(title: String(localized: "Start and uninstall"), icon: "trash", wide: true, loud: true, tint: Palette.fail) { start(work) }
                    QuietButton(title: String(localized: "Cancel")) { dismiss() }
                }
            case .access:
                heading(work, String(localized: "Start device access first"),
                        String(format: String(localized: "%@ right after that"), work.coming))
                choices(String(format: String(localized: "Start and %@"), verb), icon: "access") { start(work) }
            case .restart:
                heading(work, String(localized: "Restart your iPhone first"),
                        String(format: String(localized: "Then start device access and %@ %@"), verb,
                               app == nil ? String(localized: "your apps") : name))
                choices(String(localized: "Restart iPhone"), icon: "refresh") {
                    popup = .restart {
                        log.add("$ restart", .command)
                        log.add("restarting the iPhone")
                        remember(work)
                        device.restart()
                        Task {
                            let ok = await DeviceService.shared.forcePanic()
                            if !ok { log.add("the restart request was refused", .error) }
                        }
                        dismiss()
                    }
                }
            case .system:
                heading(work, String(localized: "This iOS version isn't supported"),
                        String(format: String(localized: "Freeside works on %@ and you have %@"),
                               Device.supportedRange, device.osVersion))
                Pill(title: String(localized: "OK"), wide: true, loud: true) { dismiss() }
            case .container(let kind):
                heading(work, String(localized: "Freeside can't install from here"),
                        String(format: String(localized: "Install it outside of %@ with SideStore, AltStore or Zeus"), kind.place))
                Pill(title: String(localized: "OK"), wide: true, loud: true) { dismiss() }
            }
        }
    }

    private func choices(_ title: String, icon: String? = nil, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            Pill(title: title, icon: icon, wide: true, loud: true, action: action)
            QuietButton(title: String(localized: "Not now")) { dismiss() }
        }
    }

    // MARK: Running

    private func steps(_ app: AppItem) -> [RunPlan.Step] {
        [.init(title: String(localized: "Preparing"), icon: "folder")]
            + (app.options.tweaks.isEmpty ? [] : [.init(title: String(localized: "Adding tweaks"), icon: "tweak")])
            + [.init(title: String(localized: "Signing"), icon: "key")]
            + (replaced == nil ? [] : [.init(title: String(localized: "Removing the old one"), icon: "trash")])
            + [.init(title: String(localized: "Installing"), icon: "install")]
    }

    private func run(_ app: AppItem, _ job: Job) -> some View {
        let source = library.sourceForInstall(of: app, job: job) ?? app
        let steps = steps(source)
        let signStep = source.options.tweaks.isEmpty ? 1 : 2
        let installStep = steps.count - 1
        let isUpdate = job == .update
        let targetVersion = source.shownVersion.isEmpty ? (app.update ?? app.version) : source.shownVersion
        let tweaks = source.options.tweaks
        let finishedLine: String
        if isUpdate {
            finishedLine = String(format: String(localized: "You have version %@ now"), targetVersion)
        } else if tweaks.isEmpty {
            finishedLine = String(localized: "You find it on your Home Screen")
        } else if tweaks.count == 1 {
            finishedLine = String(format: String(localized: "%@ is in it"), tweaks[0])
        } else {
            finishedLine = String(format: String(localized: "%lld tweaks are in it"), tweaks.count)
        }
        return RunView(plan: RunPlan(
            art: app.shownArt,
            app: app.shownName,
            command: "\(job.rawValue.lowercased()) \(app.shownName)",
            steps: steps,
            weakStep: source.options.tweaks.isEmpty ? 1 : 2,
            running: job == .install
                ? String(format: String(localized: "Installing %@"), app.shownName)
                : String(format: String(localized: "Updating %@"), app.shownName),
            line: job == .update && app.update != nil
                ? String(format: String(localized: "Version %@ to %@"), app.version, app.update ?? "")
                : facts(source),
            detail: app.shownBundle,
            hint: String(localized: "Keep Freeside open until it's done"),
            done: isUpdate
                ? String(format: String(localized: "%@ is updated"), app.shownName)
                : String(format: String(localized: "%@ is installed"), app.shownName),
            doneLine: finishedLine,
            failed: String(format: String(localized: "Couldn't %@ %@"), Self.verb(job), app.shownName),
            button: String(localized: "Open"),
            onButton: {
                if let bundleID = DeviceService.shared.lastInstalledBundleID {
                    DeviceService.shared.openApp(bundleID: bundleID)
                }
            },
            operation: { progress in
                guard device.isRunning else {
                    throw ProblemError(problem: .accessStopped, technical: "Device Access isn't running before \(job.rawValue.lowercased())")
                }
                progress(0)
                let path = try await resolveIPAPath(for: source)
                let profile = SigningProfiles.shared.match(source) ?? SigningProfiles.shared.match(app)
                    ?? SigningProfiles.shared.current(for: source.bundle)
                let bundleID = try await DeviceService.shared.install(path: path, options: source.options,
                                                                      profilePath: profile?.path ?? "",
                                                                      replacingBundleID: app.replacesBundle ?? "") { engineStage in
                    let visual = switch engineStage {
                    case 0: 0
                    case 1: signStep
                    case 2: installStep
                    default: steps.count
                    }
                    progress(visual)
                }
                library.markSideloaded(bundleID)
                await library.finish(app, job, source: source, ipaPath: path)
                log.add("\(isUpdate ? "Updated" : "Installed") \(app.shownName) (\(bundleID))")
            }
        ), fix: { fix($0, .app(app, job)) }) { _ in }
    }

    private func fix(_ fix: Problem.Fix, _ work: Work) {
        switch fix {
        case .signing:
            extra = .signing
        case .options:
            let app: AppItem? = switch work {
            case .app(let app, _): app
            case .updates(let apps): failedUpdateApp ?? apps.first
            case .uninstall(let app): app
            }
            if let app { extra = .options(app) }
        case .access:
            start(work)
        // The sheet does that itself.
        case .restart, .pair, .account, .terms, .signIn:
            break
        case .taken:
            guard case .app(let app, _) = work else { return }
            // Freeside did not see it before, so the app itself stands for what is in the way.
            withAnimation(Motion.glide) { step = .taken(app, by: library.blocker(of: app) ?? app, work) }
        }
    }

    /// One after the other, a step for each app. One that fails does not stop
    /// the rest; the end says which app it was.
    private func updateAll(_ apps: [AppItem]) -> some View {
        RunView(plan: RunPlan(
            command: "update all",
            steps: apps.map { .init(title: $0.shownName, app: ($0.shownArt, $0.shownName), detail: $0.shownBundle) },
            weakStep: 0,
            running: String(format: String(localized: "Updating %lld apps"), apps.count),
            hint: String(localized: "Keep Freeside open until it's done"),
            done: String(localized: "Your apps are up to date"),
            doneLine: apps.count == 1
                ? String(localized: "1 app is updated")
                : String(format: String(localized: "%lld apps are updated"), apps.count),
            failed: String(localized: "Couldn't update your apps"),
            operation: { progress in
                guard device.isRunning else {
                    throw ProblemError(problem: .accessStopped, technical: "Device Access isn't running before update all")
                }
                var failures: [(app: AppItem, problem: Problem)] = []
                for (index, original) in apps.enumerated() {
                    // Stopping after the app that is already installing is safe;
                    // the remaining ones stay in Updates for next time.
                    if Task.isCancelled { throw CancellationError() }
                    progress(index)
                    // A retry after a partial failure skips the apps that already made it.
                    let app = library.find(original) ?? original
                    let pending = library.updateItem(for: app)
                    guard app.update != nil || pending != nil else {
                        log.add("\(app.shownName) is already up to date")
                        continue
                    }
                    do {
                        var source = pending ?? library.sourceForInstall(of: app, job: .update) ?? app
                        source.options = app.options
                        let path = try await resolveIPAPath(for: source)
                        let profile = SigningProfiles.shared.match(source) ?? SigningProfiles.shared.match(app)
                            ?? SigningProfiles.shared.current(for: source.bundle)
                        let bundleID = try await DeviceService.shared.install(path: path, options: source.options,
                                                                              profilePath: profile?.path ?? "") { _ in }
                        library.markSideloaded(bundleID)
                        await library.finish(app, .update, source: source, ipaPath: path)
                        log.add("Updated \(app.shownName) (\(bundleID))")
                    } catch {
                        let problem = Problem.from(error)
                        log.add("Update failed for \(app.shownName): \(error.localizedDescription)", .error)
                        if failures.isEmpty { failedUpdateApp = app }
                        failures.append((app, problem))
                    }
                }
                if let first = failures.first {
                    let names = failures.map(\.app.shownName).formatted(.list(type: .and))
                    let title = failures.count == 1
                        ? String(format: String(localized: "Couldn't update %@"), names)
                        : String(format: String(localized: "Couldn't update %lld apps"), failures.count)
                    let line = failures.count == 1
                        ? first.problem.text
                        : String(format: String(localized: "%@ couldn't update. The others are done"), names)
                    throw ProblemError(problem: first.problem, technical: "Update all failed for \(names)",
                                       title: title, line: line)
                }
                progress(apps.count)
            }
        ), fix: { fix($0, .updates(apps)) }) { _ in }
    }

    private var refreshAll: some View {
        let count = library.updates.count
        return RunView(plan: RunPlan(
            command: "refresh",
            steps: [.init(title: String(localized: "Looking for your apps"), icon: "apps"),
                     .init(title: String(localized: "Checking for updates"), icon: "update")],
            weakStep: 1,
            running: String(localized: "Refreshing your apps"),
            done: String(localized: "Your list is fresh"),
            doneLine: count == 0
                ? String(localized: "There are no updates right now")
                : count == 1
                    ? String(localized: "1 update is waiting for you")
                    : String(format: String(localized: "%lld updates are waiting for you"), count),
            failed: String(localized: "Couldn't refresh your apps"),
            operation: { progress in
                progress(0)
                await library.reload()
                progress(1)
                await sources.refresh()
                library.checkSourceUpdates(sources.sources)
            }
        )) { _ in }
    }

    // MARK: Files

    /// Returns the local IPA to install, downloading a source app first when needed.
    private func resolveIPAPath(for app: AppItem) async throws -> String {
        let fm = FileManager.default
        if let local = app.localPath {
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: local, isDirectory: &isDirectory), !isDirectory.boolValue,
               local.lowercased().hasSuffix(".ipa") {
                if DeviceService.isValidIPAFile(local) { return local }
                if app.download != nil {
                    try? fm.removeItem(atPath: local)
                } else {
                    throw DeviceServiceError.invalidIPA
                }
            }
        }
        if let remote = app.download, let url = URL(string: remote) {
            return try await DeviceService.shared.downloadIPA(from: url, suggestedName: "\(app.name).ipa")
        }
        throw DeviceServiceError.missingFile
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            report(String(localized: "That file couldn't be opened"),
                   String(localized: "Save it to your iPhone in the Files app and pick it again"))
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                report(String(localized: "That file couldn't be copied"),
                       String(localized: "Free up some space and try again"))
                return
            }
            var name = url.lastPathComponent
            if !name.lowercased().hasSuffix(".ipa") { name += ".ipa" }
            name = name
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
            let dest = docs.appendingPathComponent(name)
            do {
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.copyItem(at: url, to: dest)
                syncFileToDisk(dest)
                let fallback = dest.deletingPathExtension().lastPathComponent
                Task {
                    let item = await Self.ipaItem(path: dest.path, fallbackName: fallback)
                    files = await Self.localIPAs()
                    add(item)
                }
            } catch {
                report(String(localized: "That file couldn't be copied"),
                       String(localized: "Free up some space and try again"))
            }
        }
    }

    /// Waits until the file picker has gone, or the pop-up would not open.
    private func report(_ title: String, _ text: String) {
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            popup = .problem(title, text)
        }
    }

    /// An item for a local IPA, with name, bundle ID, version and icon read
    /// from the IPA when it can be read.
    static func ipaItem(path: String, fallbackName: String) async -> AppItem {
        let fm = FileManager.default
        let attributes = try? fm.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value
        let info = await DeviceService.shared.ipaInfo(path: path)
        let name = (info?.name.isEmpty == false) ? info!.name : fallbackName
        return AppItem(
            name: name,
            bundle: info?.bundle ?? "",
            art: info?.icon,
            version: info?.version ?? "",
            size: size.map { Int64($0).formatted(.byteCount(style: .file)) },
            minimum: info?.minimum,
            build: info?.build ?? "",
            installed: false,
            localPath: path,
            added: String(localized: "Today")
        )
    }

    private static func localIPAs() async -> [AppItem] {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return [] }
        let dirs = [docs, docs.appendingPathComponent("Downloads", isDirectory: true)]
        var paths: [(name: String, path: String)] = []
        for dir in dirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for name in names where name.lowercased().hasSuffix(".ipa") && !name.hasPrefix("_") {
                paths.append((name: (name as NSString).deletingPathExtension,
                              path: dir.appendingPathComponent(name).path))
            }
        }
        var found: [AppItem] = []
        for entry in paths {
            found.append(await ipaItem(path: entry.path, fallbackName: entry.name))
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// A quiet line above a button that does something else first. Not a warning, because nothing is wrong.
struct StartsFirst: View {
    let text: String

    init(text: String = String(localized: "Device access isn't running so it starts first")) { self.text = text }

    /// Says what creating the profile takes, for an app that has none.
    init(profile app: AppItem?) {
        let cost = app.map { AppleAccount.shared.cost(of: SigningProfiles.shared.appID(for: $0)) }
        switch cost {
        case nil: self.init()
        case .one(let left):
            self.init(text: String(format: String(localized: "Creates its profile first and uses 1 of your %@"),
                                   ProfileFlow.count(left)))
        case .some(.none): self.init(text: String(localized: "Creates its profile first"))
        case .unknown: self.init(text: String(localized: "Creates its profile first and uses 1 App ID"))
        case .tooMuch: self.init(text: String(localized: "It needs 1 App ID and you have none left this week"))
        }
    }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Palette.quiet)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
    }
}

private extension UTType {
    static let ipa = UTType(filenameExtension: "ipa") ?? .data
}
