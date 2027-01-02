import SwiftUI

@main
struct FreesideApp: App {
    @State private var sources = SourceLibrary()
    @State private var apps = AppLibrary()
    @State private var device = Device()
    @State private var log = LogStore()
    @State private var updates = AppUpdate()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(sources)
                .environment(apps)
                .environment(device)
                .environment(log)
                .environment(updates)
                .onAppear {
                    Pairing.shared.trace = { [log] in log.add($0, .debug) }
                }
        }
    }
}

enum AppTab: String, CaseIterable {
    case home = "Home", apps = "Apps", sources = "Sources", settings = "Settings"
}

enum Sheet: Identifiable, Hashable {
    case file
    /// An IPA was shared to Freeside.
    case shared(AppItem)
    /// `isSure` when the button already said that device access starts first. Then nothing asks again.
    case run(AppItem, Job, isSure: Bool = false)
    /// Only while device access is not running. It starts first and then the app goes.
    case uninstall(AppItem)
    case refreshAll
    case updateAll
    case addSource
    case verify
    /// Certificate and profile, over whatever needs them.
    case signing

    var id: Self { self }
}

/// Opens a sheet from anywhere in the app.
struct ShowSheet {
    var open: (Sheet) -> Void = { _ in }
    func callAsFunction(_ sheet: Sheet) { open(sheet) }
}

/// Switches the main tab, for buttons that lead back to Home.
struct OpenTab {
    var open: (AppTab) -> Void = { _ in }
    func callAsFunction(_ tab: AppTab) { open(tab) }
}

extension EnvironmentValues {
    @Entry var show = ShowSheet()
    @Entry var openTab = OpenTab()
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppUpdate.self) private var updates
    @Environment(Device.self) private var device
    @Environment(SourceLibrary.self) private var sources
    @Environment(AppLibrary.self) private var library
    @Environment(LogStore.self) private var log

    @State private var tab: AppTab = .start
    @State private var sheet: Sheet?
    @State private var startupSigningProblem: SigningProblem?
    @State private var sharePopup: Popup?
    @State private var didStart = false

    var body: some View {
        @Bindable var updates = updates
        Group {
            #if DEBUG
            if let screen = DirectScreen.current {
                NavigationStack { screen }
            } else {
                tabs
            }
            #else
            tabs
            #endif
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .addSource: AddSourceSheet()
            case .verify: VerifySheet()
            case .signing:
                NavigationStack {
                    SigningIdentityPage(startupProblem: startupSigningProblem)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { self.sheet = nil } }
                        }
                }
                .onAppear { startupSigningProblem = nil }
            default:
                InstallSheet(start: sheet, device: device, updates: library.updates, library: library)
            }
        }
        .sheet(isPresented: $updates.showsSheet) { UpdateSheet() }
        // Outside of the sheets, so what is in them can open one too.
        .environment(\.show, ShowSheet { sheet = $0 })
        .environment(\.openTab, OpenTab { newTab in
            withAnimation(Motion.quick) { tab = newTab }
        })
        #if DEBUG
        .background { DirectPopup() }
        #endif
        .overlay {
            if device.showRespring {
                RespringView()
                    .brightness(-1.0)
                    .ignoresSafeArea()
            }
        }
        .tint(Palette.ink)
        .preferredColorScheme(.dark)
        .popup($sharePopup)
        .onOpenURL { url in
            handle(url)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                device.becomeActive()
                Task { await updates.check() }
            case .inactive, .background:
                device.resignActive()
            @unknown default:
                break
            }
        }
        .onChange(of: device.verification) { _, status in
            if status == .ready {
                Task {
                    await library.reload()
                    library.checkSourceUpdates(sources.sources)
                }
            }
        }
        .task {
            log.startCapture()
            guard !didStart else { return }
            didStart = true
            // Apple's developer portal needs the UDID to put this iPhone in a profile.
            DeviceIdentity.known = { DeviceService.deviceUDID }
            AppLibrary.cleanupStaleInboxArtifacts()
            await library.reload()
            await library.repairMissingIcons()
            #if DEBUG
            if case .shared(let app) = DirectScreen.sheet {
                sheet = .shared(library.add(app))
            } else if let start = DirectScreen.sheet {
                sheet = start
            }
            #endif
            await updates.check()
            #if DEBUG
            // "-waiting Dune" looks like the start after a restart.
            if let name = UserDefaults.standard.string(forKey: "waiting"),
               let app = (library.installed + library.saved).first(where: { $0.name == name }) {
                library.waiting = .init(app: app.id, job: app.isInstalled ? .update : .install)
            }
            #endif
            await sources.refreshIfOld()
            library.checkSourceUpdates(sources.sources)
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Tab(tab.rawValue, image: "Icons/\(tab.rawValue.lowercased())", value: tab) {
                    NavigationStack {
                        switch tab {
                        case .home: HomeView()
                        case .apps: AppsView()
                        case .sources: SourcesView()
                        case .settings: SettingsView()
                        }
                    }
                }
                .badge(tab == .apps ? library.updates.count : 0)
            }
        }
    }

    /// Handles certificate callbacks from SideStore / AltStore and IPAs shared from Files or other apps.
    private func handle(_ url: URL) {
        if SigningIdentityImport.isCallback(url) {
            if let problem = SigningIdentityImport.handleCallback(url) {
                log.add("Certificate import failed: \(problem.title)", .error)
                startupSigningProblem = problem
                sheet = .signing
            } else {
                log.add("Signing certificate imported")
            }
            return
        }
        guard url.isFileURL else {
            log.add("Ignored non-file URL (scheme=\(url.scheme ?? "none"))", .debug)
            return
        }
        let ext = url.pathExtension.lowercased()
        log.add("Received shared file: \(url.lastPathComponent) (.\(ext.isEmpty ? "none" : ext))")
        let accessed = url.startAccessingSecurityScopedResource()
        guard ext == "ipa" || ext == "zip" || ext.isEmpty else {
            if accessed { url.stopAccessingSecurityScopedResource() }
            log.add("Unsupported shared file: \(url.lastPathComponent)", .error)
            sharePopup = .problem("That file isn't supported", "Share an .ipa file with Freeside")
            return
        }
        Task { await acceptSharedIPA(url, ext: ext, accessed: accessed) }
    }

    /// Receives an .ipa shared from Files or another app via the share sheet.
    private func acceptSharedIPA(_ url: URL, ext: String, accessed: Bool) async {
        do {
            let dest = try await AppLibrary.importIPA(from: url, accessed: accessed)
            let item = await InstallSheet.ipaItem(
                path: dest.path,
                fallbackName: dest.deletingPathExtension().lastPathComponent
            )
            if ext != "ipa" && item.bundle.isEmpty {
                try? FileManager.default.removeItem(at: dest)
                throw IPAImportError.notAnIPA
            }
            let added = library.add(item)
            log.add("Accepted shared IPA: \(added.shownName)")
            if sheet != nil {
                sheet = nil
                try? await Task.sleep(for: .milliseconds(350))
            }
            sheet = .shared(added)
        } catch {
            log.add("Couldn't accept shared IPA: \(error.localizedDescription)", .error)
            sharePopup = .problem("That IPA couldn't be opened", error.localizedDescription)
        }
    }
}

private extension AppTab {
    /// Test builds can start on another tab with "-start-tab-apps" and so on.
    static var start: AppTab {
        let arguments = ProcessInfo.processInfo.arguments
        return allCases.first { arguments.contains("-start-tab-\($0.rawValue.lowercased())") } ?? .home
    }
}

#if DEBUG
/// Opens one screen or sheet right after launch, to look at it without tapping there.
/// `-screen signing`, `-screen logs`, `-screen app:Ridge`, `-screen options:Dune`,
/// `-sheet add`, `-sheet shared`, `-sheet install:Dune`, `-sheet update:Ridge`, `-sheet refresh`, `-sheet start`,
/// `-sheet source`, `-fails profileMismatch` for the next run.
struct DirectScreen: View {
    let name: String
    let app: AppItem?
    @Environment(AppLibrary.self) private var library
    @Environment(SourceLibrary.self) private var sources

    static var current: DirectScreen? {
        if ProcessInfo.processInfo.arguments.contains("-signing-preview") { return DirectScreen(name: "signing", app: nil) }
        return parts("screen").map { DirectScreen(name: $0.name, app: $0.app) }
    }

    static var sheet: Sheet? {
        guard let (name, app) = parts("sheet") else { return nil }
        return switch name {
        case "add": .file
        case "shared": .shared(Sample.files.first { $0.name == app?.name } ?? Sample.files[0])
        case "refresh": .refreshAll
        case "updates": .updateAll
        case "start": .verify
        case "source": .addSource
        case "install": app.map { .run($0, .install) }
        case "update": app.map { .run($0, .update) }
        case "uninstall": app.map { .uninstall($0) }
        default: nil
        }
    }

    static func parts(_ key: String) -> (name: String, app: AppItem?)? {
        guard let value = UserDefaults.standard.string(forKey: key) else { return nil }
        let words = value.split(separator: ":").map(String.init)
        guard let name = words.first else { return nil }
        return (name, words.count > 1 ? (Sample.apps + Sample.files).first { $0.name == words[1] } : nil)
    }

    var body: some View {
        switch (name, app) {
        case ("signing", _): SigningIdentityPage()
        case ("logs", _): LogsView()
        case ("servers", _): ServersPage()
        case ("account", _): AccountPage()
        // "-used YES" puts tweaks into a few apps.
        case ("tweaks", _): TweaksPage().onAppear {
            guard UserDefaults.standard.bool(forKey: "used") else { return }
            for (index, app) in library.installed.filter(\.canBeChanged).enumerated() {
                var options = app.options
                options.tweaks = index == 0 ? TweakFiles.all : index < 5 ? Array(TweakFiles.all.prefix(1)) : []
                library.set(options, for: app)
                Task { await library.finish(app, .install) }
            }
        }
        case ("app", let app?): AppPage(app: app)
        case ("options", let app?): OptionsPage(app: app, options: Binding { library.find(app)?.options ?? app.options } set: { library.set($0, for: app) })
            .onAppear {
                if library.find(app) == nil { library.add(app) }
                // "-changed YES" shows it with a few things changed.
                if UserDefaults.standard.bool(forKey: "changed") {
                    var some = InstallOptions()
                    (some.name, some.tweaks) = ("\(app.name) Two", ["Cleaner.dylib", "Gone.dylib"])
                    some.icon = UIImage(named: "Art/haze")?.pngData().flatMap { InstallOptions.saveIcon(from: $0) } ?? ""
                    if UserDefaults.standard.bool(forKey: "second") { some.bundle = "com.example.second" }
                    library.set(some, for: app)
                }
            }
        // "-screen source:PPSSPP" shows an app out of your sources.
        case ("source", _):
            let found = sources.sources.flatMap(\.apps).first { "source:\($0.name)" == UserDefaults.standard.string(forKey: "screen") }
            if let found { AppPage(app: AppItem(found), isBrowsing: true).id(found) }
        default: HomeView()
        }
    }
}

/// `-popup remove:Ridge`, `-popup source`, `restart`, `panic`, `clear`, `report` or `password` shows one pop-up right after launch.
private struct DirectPopup: View {
    @Environment(SourceLibrary.self) private var sources
    @State private var popup: Popup?

    var body: some View {
        Color.clear.popup($popup).task {
            guard let (name, app) = DirectScreen.parts("popup") else { return }
            try? await Task.sleep(for: .milliseconds(500))
            popup = switch name {
            case "remove": app.map { .remove($0) {} }
            case "source": sources.sources.first.map { .remove($0) {} }
            case "restart": .restart {}
            case "panic": .panic {}
            case "clear": .clearLog {}
            case "report": .report {}
            case "password": Popup(icon: "key", color: Palette.steel, title: "Certificate password",
                                   text: "You got it when you exported it. Leave it empty if there was none",
                                   field: .init(prompt: "Password", done: "Add certificate") { _ in })
            default: nil
            }
        }
    }
}
#endif

#Preview {
    RootView()
        .environment(SourceLibrary())
        .environment(AppLibrary())
        .environment(Device())
        .environment(LogStore())
        .environment(AppUpdate())
}

#Preview("Nothing yet") {
    RootView()
        .environment(SourceLibrary())
        .environment(AppLibrary(apps: []))
        .environment(Device())
        .environment(LogStore(lines: []))
        .environment(AppUpdate())
}
