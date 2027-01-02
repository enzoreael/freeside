import Foundation
import Observation
import Darwin

/// Apps on this iPhone, read from the system application list, the library of
/// IPA files kept for later, and newer builds waiting to be installed.
@Observable
final class AppLibrary {
    private(set) var apps: [AppItem]
    private(set) var saved: [AppItem] = []
    /// Newer builds for installed apps, keyed by bundle ID.
    private(set) var pendingUpdates: [String: AppItem] = [:]
    /// Last used install options per original IPA Bundle ID. Kept after an
    /// install so updates and shared copies reuse the same settings.
    private(set) var optionMemory: [String: InstallOptions] = [:]
    /// The IPA of every app Freeside installed, keyed by the installed Bundle
    /// ID. It stays out of the library while the app is installed and comes
    /// back under Not installed when the app is uninstalled.
    private(set) var archivedIPAs: [String: AppItem] = [:]
    /// The list the Apps page shows. It follows the app: into the library, then to the installed ones.
    var shelf: AppsView.Shelf = .installed
    /// An install or update that a restart got in the way of. Saved to disk
    /// before the phone restarts, and offered on Home afterwards.
    var waiting: Waiting? {
        didSet { persistWaiting() }
    }

    struct Waiting: Codable, Equatable {
        let app: String
        let job: Job
    }

    /// The app waiting after a restart, installed or saved in the library.
    /// A saved copy wins for a fresh install because it may carry newer options
    /// or the newer IPA; an update targets the installed app.
    var waitingApp: AppItem? {
        guard let waiting else { return nil }
        if waiting.job == .install, let copy = saved.first(where: { $0.id == waiting.app }) {
            return copy
        }
        return installed.first { $0.id == waiting.app } ?? saved.first { $0.id == waiting.app }
    }

    /// What was just deleted or uninstalled, and how to take it back. The IPA
    /// file itself is kept in Documents, so Undo always has it.
    var gone: Gone?
    private(set) var isLoading = false

    @ObservationIgnored private let service = DeviceService.shared
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let savedKey = "freeside.library.v1"
    private static let sideloadedKey = "freeside.sideloaded.v1"
    private static let updatesKey = "freeside.updates.v1"
    private static let optionMemoryKey = "freeside.optionsMemory.v1"
    private static let archivedKey = "freeside.archivedIPAs.v1"
    private static let waitingKey = "freeside.waiting.v1"

    init(apps: [AppItem] = []) {
        self.apps = apps
        saved = Self.load([AppItem].self, key: Self.savedKey, defaults: defaults) ?? []
        pendingUpdates = Self.load([String: AppItem].self, key: Self.updatesKey, defaults: defaults) ?? [:]
        optionMemory = Self.load([String: InstallOptions].self, key: Self.optionMemoryKey, defaults: defaults) ?? [:]
        archivedIPAs = Self.load([String: AppItem].self, key: Self.archivedKey, defaults: defaults) ?? [:]
        waiting = Self.load(Waiting.self, key: Self.waitingKey, defaults: defaults)
        pruneMissing()
        normalizeIconReferences()
        applyPendingUpdates()
    }

    var installed: [AppItem] { apps.filter(\.isInstalled) }
    var updates: [AppItem] { installed.filter { $0.update != nil } }
    /// Installed and saved apps that have an IPA Freeside can change.
    var changeable: [AppItem] { (installed + saved).filter(\.canBeChanged) }

    /// The icon of the app a profile or an App ID belongs to.
    func art(of name: String) -> String? { (apps + saved).first { $0.name == name }?.shownArt }

    /// The apps that use a profile. More than one when its App ID was chosen for another app too.
    func apps(using profile: SigningProfile) -> [AppItem] {
        profile.fitsAnyApp ? [] : apps.filter { $0.options.matchesProfileAppID && SigningProfiles.shared.match($0)?.id == profile.id }
    }

    /// The app that is on the phone with an ID. Another one with the same ID takes its place.
    func installed(with id: String, except app: AppItem) -> AppItem? {
        installed.first { $0.id != app.id && ($0.installedBundle ?? $0.bundle) == id }
    }

    /// Turns Use profile App ID on or off. The same setting as in Install options.
    /// With another App ID than its own when `appID` is not empty.
    func use(_ isOn: Bool, profileOf app: AppItem, appID: String = "") {
        guard var options = find(app)?.options ?? saved.first(where: { $0.id == app.id })?.options else { return }
        (options.matchesProfileAppID, options.profileAppID) = (isOn, isOn ? appID : "")
        set(options, for: app)
    }

    func find(_ app: AppItem) -> AppItem? {
        // A saved IPA can share a Bundle ID with an installed app. Keep the
        // library entry pointing at the saved item so its install options and
        // update notice stay reachable; installed pages keep using apps.
        if !app.isInstalled, let savedItem = saved.first(where: { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }) {
            return savedItem
        }
        if let installed = apps.first(where: { $0.id == app.id }) { return installed }
        // A source app can be installed under the profile's App ID, which is
        // different from the source's Bundle ID. Remembered options bridge it.
        var probe = app
        if let remembered = optionMemory[app.bundle] { probe.options = remembered }
        if let installed = apps.first(where: { $0.bundle == probe.shownBundle }) { return installed }
        return saved.first { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }
    }

    /// True when a source app is on the phone, including when it was installed
    /// under the profile's App ID.
    func isInstalled(_ source: SourceApp) -> Bool {
        var item = AppItem(source)
        if let remembered = optionMemory[item.bundle] { item.options = remembered }
        return installed.contains { $0.bundle == item.shownBundle || $0.bundle == item.bundle }
    }

    /// The newer build waiting for an installed app, if there is one. A saved
    /// library copy keeps its original Bundle ID, so also match the Bundle ID
    /// it installs as (which the profile can change) and its file path.
    func updateItem(for app: AppItem) -> AppItem? {
        if let direct = pendingUpdates[app.bundle] { return direct }
        let target = app.shownBundle
        return pendingUpdates.first { key, pending in
            key == target
                || (app.localPath != nil && pending.localPath == app.localPath)
                || (pending.bundle == app.bundle && !(app.update ?? "").isEmpty && pending.version == app.update)
        }?.value
    }

    /// The IPA to use for an install or update. A pending source download comes
    /// first for updates; installing an already installed app again uses the
    /// IPA kept from Freeside's own install. New apps use the library copy or
    /// the source entry itself.
    func sourceForInstall(of app: AppItem, job: Job) -> AppItem? {
        if job == .update, let pending = updateItem(for: app) {
            // The newer IPA and the options chosen for this install go in together.
            var copy = pending
            copy.options = app.options
            return copy
        }
        if app.isInstalled {
            let kept = archivedIPAs[app.bundle]
                ?? saved.first { $0.id == app.id || $0.id == app.bundle }
            if var kept = kept {
                // Options chosen on the installed app's page win over the copy
                // saved when it was first installed.
                kept.options = app.options
                return kept
            }
        }
        if let saved = saved.first { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) } {
            return saved
        }
        return app
    }

    func reload() async {
        isLoading = true
        let fresh = await service.installedApps()
        let marks = sideloadedIDs
        // Drop updates whose app is gone, or whose version is no longer newer.
        for (bundle, incoming) in pendingUpdates {
            guard let installed = fresh.first(where: { $0.bundle == bundle }) else {
                pendingUpdates.removeValue(forKey: bundle)
                continue
            }
            if !incoming.version.isEmpty, !Self.isNewer(incoming.version, than: installed.version) {
                pendingUpdates.removeValue(forKey: bundle)
            }
        }
        persistUpdates()
        let previous = Dictionary(apps.map { ($0.bundle, $0) }, uniquingKeysWith: { first, _ in first })
        apps = fresh.map { app -> AppItem in
            var app = app
            // The engine marks apps carrying Freeside's own provisioning
            // profile; the recorded set also covers installs from older builds.
            let marked = marks.contains(app.bundle)
            app.sideloaded = app.sideloaded || marked
            app.freesideInstalled = app.freesideInstalled || marked
            // Another team or the App Store means iOS will not replace it directly.
            let signingTeam = DeviceService.signingProfileTeamID()
            let otherTeam = !app.teamID.isEmpty && !signingTeam.isEmpty && app.teamID != signingTeam
            app.isFromElsewhere = !app.sideloaded || otherTeam
            if let incoming = pendingUpdates[app.bundle] { app.update = incoming.version }

            // What the copy on the phone was installed with comes from the IPA
            // kept at install time, not from options edited but not installed yet.
            let archived = archivedIPAs[app.bundle]?.options
            let remembered = app.freesideInstalled ? rememberedOptions(matching: app) : nil
            let installed = archived ?? remembered ?? InstallOptions()
            app.installedOptions = installed
            app.installedBundle = app.bundle
            if let old = previous[app.bundle], old.hasOpenChanges {
                app.options = old.options
            } else {
                app.options = installed
            }
            if app.added == nil { app.added = archivedIPAs[app.bundle]?.added }
            return app
        }
        pruneMissing()
        isLoading = false
    }

    /// An IPA came in, picked here or kept from before. It always joins the
    /// library as a normal installable file, even when an installed copy has a
    /// different version. A genuinely newer build is also offered as an update
    /// on the installed app's page; older builds stay normal installs.
    ///
    /// Remembered options are applied to the incoming copy unless it already
    /// carries explicit options. Returns the stored library item.
    @discardableResult
    func add(_ app: AppItem) -> AppItem {
        var copy = app
        copy.installed = false
        copy.update = nil
        copy.bundlePath = nil
        let existing = saved.first { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }
        if !copy.options.isChanged {
            if let existing, existing.options.isChanged {
                copy.options = existing.options
            } else if let remembered = optionMemory[copy.bundle] {
                copy.options = remembered
            }
            // Use profile App ID is never on by itself for a new IPA. Only an
            // installed app keeps it, or its update would become a second app.
            if find(app)?.isInstalled != true {
                copy.options.matchesProfileAppID = false
                copy.options.profileAppID = ""
            }
        }
        if let index = saved.firstIndex(where: { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }) {
            saved[index] = copy
        } else {
            saved.append(copy)
        }
        persist()
        let target = copy.shownBundle
        let installed = apps.first { $0.bundle == target } ?? apps.first { $0.bundle == copy.bundle }
        if !copy.bundle.isEmpty, let installed, Self.isNewer(copy.version, than: installed.version) {
            // Updates are keyed by the installed Bundle ID, which can differ
            // from the IPA's original Bundle ID when Use profile App ID is on.
            pendingUpdates[installed.bundle] = copy
            persistUpdates()
            applyPendingUpdates()
        }
        shelf = .saved
        return copy
    }

    /// True when `candidate` is a later version than `current`. Missing or
    /// non-numeric versions never trigger an update prompt.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let left = candidate.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" }).map(String.init)
        let right = current.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" }).map(String.init)
        guard !left.isEmpty, !right.isEmpty else { return false }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : "0"
            let b = index < right.count ? right[index] : "0"
            if let x = Int(a), let y = Int(b) {
                if x != y { return x > y }
            } else if a != b {
                return a > b
            }
        }
        return false
    }

    /// Looks through the sources for newer versions of installed apps.
    func checkSourceUpdates(_ sources: [Source]) {
        let all = sources.flatMap(\.apps)
        guard !all.isEmpty else { return }
        var changed = false
        for app in installed where !app.bundle.isEmpty {
            // Match the installed Bundle ID either directly, or through the
            // remembered options when Use profile App ID changed the Bundle ID.
            var incoming: AppItem?
            for candidate in all {
                guard let version = candidate.version, !version.isEmpty,
                      Self.isNewer(version, than: app.version) else { continue }
                var item = AppItem(candidate)
                if let remembered = optionMemory[item.bundle] { item.options = remembered }
                if item.shownBundle == app.bundle || item.bundle == app.bundle {
                    incoming = item
                    break
                }
            }
            guard let incoming else { continue }
            if let existing = pendingUpdates[app.bundle], existing.localPath != nil { continue }
            if pendingUpdates[app.bundle]?.version == incoming.version,
               pendingUpdates[app.bundle]?.download == incoming.download { continue }
            pendingUpdates[app.bundle] = incoming
            changed = true
        }
        if changed {
            persistUpdates()
            applyPendingUpdates()
        }
    }

    /// Keeps install options with a saved library entry and remembers them for
    /// future updates or shared copies of the same IPA.
    func set(_ options: InstallOptions, for app: AppItem) {
        remember(options, for: app.bundle)
        let key = pendingKey(for: app)
        if let key, var pending = pendingUpdates[key] {
            pending.options = options
            pendingUpdates[key] = pending
            persistUpdates()
        }
        // Options changed on an installed app's page should survive closing it.
        if app.isInstalled, let index = apps.firstIndex(where: { $0.id == app.id || $0.bundle == app.bundle }) {
            apps[index].options = options
        }
        if let index = saved.firstIndex(where: { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }) {
            saved[index].options = options
            persist()
        }
    }

    /// Remembers the options used for an original IPA Bundle ID.
    func remember(_ options: InstallOptions, for bundle: String) {
        guard !bundle.isEmpty else { return }
        if optionMemory[bundle] == options { return }
        optionMemory[bundle] = options
        persistMemory()
    }

    /// The saved options for an original IPA Bundle ID, if there are any.
    func rememberedOptions(for bundle: String) -> InstallOptions? {
        guard !bundle.isEmpty else { return nil }
        return optionMemory[bundle]
    }

    /// Saved options for an installed app, including the case where Use
    /// profile App ID changed the installed Bundle ID.
    func rememberedOptions(matching app: AppItem) -> InstallOptions? {
        if let direct = optionMemory[app.bundle], direct.isChanged { return direct }
        for (bundle, options) in optionMemory where options.isChanged && !bundle.isEmpty {
            let probe = AppItem(name: app.name, bundle: bundle, art: nil, version: app.version,
                                size: nil, options: options)
            if probe.shownBundle == app.bundle { return options }
        }
        return nil
    }

    private func pendingKey(for app: AppItem) -> String? {
        if pendingUpdates[app.bundle] != nil { return app.bundle }
        let target = app.shownBundle
        return pendingUpdates.first { key, pending in
            key == target
                || (app.localPath != nil && pending.localPath == app.localPath)
                || (app.download != nil && pending.download == app.download && pending.version == app.version)
        }?.key
    }

    /// Remembers that Freeside installed this bundle, so it can show the Sideloaded note.
    func markSideloaded(_ bundleID: String) {
        guard !bundleID.isEmpty else { return }
        var marks = sideloadedIDs
        marks.insert(bundleID)
        defaults.set(Array(marks), forKey: Self.sideloadedKey)
        defaults.synchronize()
    }

    /// Finishes a successful install or update. `source` is the IPA that was
    /// installed (a pending update, a library copy or a source app), and
    /// `ipaPath` is the local IPA the engine actually used, kept for later.
    func finish(_ app: AppItem, _ job: Job, source: AppItem? = nil, ipaPath: String? = nil) async {
        if job == .install || job == .update {
            let used = source ?? app
            let installedBundle = service.lastInstalledBundleID.flatMap { $0.isEmpty ? nil : $0 }
                ?? (app.shownBundle.isEmpty ? app.bundle : app.shownBundle)
            if waiting?.app == app.id || waiting?.app == source?.id || waiting?.app == installedBundle {
                waiting = nil
            }
            // Option memory stays keyed by the original IPA Bundle ID. For an
            // installed app whose Bundle ID was changed by the profile, the
            // original key is already remembered from its first install.
            if source != nil || used.bundle != installedBundle {
                remember(used.options, for: used.bundle)
            }
            var kept = used
            kept.installed = false
            kept.update = nil
            kept.bundlePath = nil
            if kept.added == nil { kept.added = Date.now.formatted(date: .abbreviated, time: .omitted) }
            if let ipaPath, FileManager.default.fileExists(atPath: ipaPath) { kept.localPath = ipaPath }
            if let path = kept.localPath, FileManager.default.fileExists(atPath: path) {
                archivedIPAs[installedBundle] = kept
                // Replacing the installed app under a new Bundle ID removes
                // its old archive too, so it does not come back as a copy.
                if let replaced = app.replacesBundle, replaced != installedBundle {
                    archivedIPAs.removeValue(forKey: replaced)
                }
                persistArchived()
            }
            if let source, !source.bundle.isEmpty {
                pendingUpdates.removeValue(forKey: source.bundle)
            }
            if !app.bundle.isEmpty { pendingUpdates.removeValue(forKey: app.bundle) }
            if !installedBundle.isEmpty { pendingUpdates.removeValue(forKey: installedBundle) }
            if !kept.bundle.isEmpty { pendingUpdates.removeValue(forKey: kept.bundle) }
            persistUpdates()
            removeSaved(used)
            if kept.id != used.id { removeSaved(kept) }
            // A new Bundle ID made a second app. The copy that was already
            // installed keeps its installed settings instead of showing open edits.
            if job == .install, app.isInstalled, app.bundle != installedBundle,
               let index = apps.firstIndex(where: { $0.bundle == app.bundle }) {
                apps[index].options = apps[index].installedOptions
            }
            shelf = .installed
        }
        await reload()
    }

    func refreshAll() {
        Task { await reload() }
    }

    /// Uninstalls an app. When Freeside installed it, its IPA comes back under
    /// Not installed so it can be installed again. On failure the app stays
    /// put and false is returned.
    @discardableResult
    func uninstall(_ app: AppItem) async -> Bool {
        let ok = await service.uninstall(bundleID: app.bundle)
        if ok {
            if waiting?.app == app.bundle || waiting?.app == app.id { waiting = nil }
            var ipaInLibrary = false
            var marks = sideloadedIDs
            marks.remove(app.bundle)
            defaults.set(Array(marks), forKey: Self.sideloadedKey)
            if !app.bundle.isEmpty {
                pendingUpdates.removeValue(forKey: app.bundle)
                persistUpdates()
            }
            if let kept = archivedIPAs.removeValue(forKey: app.bundle) {
                var item = kept
                item.installed = false
                item.update = nil
                item.bundlePath = nil
                let path = item.localPath
                let exists = path.map { FileManager.default.fileExists(atPath: $0) } ?? false
                if path == nil || exists {
                    if let index = saved.firstIndex(where: { $0.id == item.id || (path != nil && $0.localPath == path) }) {
                        // A newer IPA added while the app was installed is worth
                        // keeping over the older one Freeside installed.
                        if Self.isNewer(item.shownVersion, than: saved[index].shownVersion) {
                            saved[index] = item
                        }
                    } else {
                        saved.append(item)
                    }
                    persist()
                    ipaInLibrary = true
                }
                persistArchived()
            }
            await reload()
            if !ipaInLibrary, saved.contains(where: { $0.shownBundle == app.bundle || $0.bundle == app.bundle || $0.id == app.bundle }) {
                ipaInLibrary = true
            }
            if ipaInLibrary {
                gone = Gone(text: "The IPA of \(app.shownName) is still in your library", button: "Show") { [weak self] in
                    self?.shelf = .saved
                }
            }
        }
        return ok
    }

    /// The app leaves the library, with a few seconds to take it back. The IPA
    /// file stays in Documents, so Undo brings the entry straight back.
    func delete(_ app: AppItem) {
        guard let index = saved.firstIndex(where: { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }) else { return }
        let old = saved.remove(at: index)
        if waiting?.app == old.id { waiting = nil }
        persist()
        gone = Gone(text: "\(old.shownName) is deleted") { [weak self] in
            guard let self, !self.saved.contains(where: { $0.id == old.id }) else { return }
            self.saved.insert(old, at: min(index, self.saved.count))
            self.persist()
        }
    }

    // MARK: - Storage

    private var sideloadedIDs: Set<String> {
        Set(defaults.stringArray(forKey: Self.sideloadedKey) ?? [])
    }

    /// Old builds saved the absolute path of extracted IPA icons. That path
    /// contains the app container UUID, which changes when Freeside is updated;
    /// after a restart the old container is gone and the icons disappear. Move
    /// the file into this container's icon folder and keep only its name.
    private static func normalizedIconReference(_ art: String?) -> String? {
        guard let art, !art.isEmpty else { return art }
        if art.hasPrefix(InstallOptions.extractedIconPrefix) { return art }
        guard art.hasPrefix("/") else { return art }
        let url = URL(fileURLWithPath: art)
        guard url.deletingLastPathComponent().lastPathComponent == "Icons",
              url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Freeside" else { return art }
        let name = url.lastPathComponent
        guard !name.isEmpty, !name.contains("/") else { return art }
        let fm = FileManager.default
        let dest = InstallOptions.iconDirectory.appendingPathComponent(name)
        if !fm.fileExists(atPath: dest.path), fm.fileExists(atPath: art) {
            try? fm.createDirectory(at: InstallOptions.iconDirectory, withIntermediateDirectories: true)
            try? fm.copyItem(at: URL(fileURLWithPath: art), to: dest)
        }
        return fm.fileExists(atPath: dest.path) ? InstallOptions.extractedIconPrefix + name : art
    }

    private func normalizeIconReferences() {
        var savedChanged = false
        for index in saved.indices {
            let old = saved[index].art
            let new = Self.normalizedIconReference(old)
            if new != old { saved[index].art = new; savedChanged = true }
        }
        var pendingChanged = false
        for key in Array(pendingUpdates.keys) {
            guard var app = pendingUpdates[key] else { continue }
            let old = app.art
            app.art = Self.normalizedIconReference(old)
            if app.art != old { pendingUpdates[key] = app; pendingChanged = true }
        }
        var archivedChanged = false
        for key in Array(archivedIPAs.keys) {
            guard var app = archivedIPAs[key] else { continue }
            let old = app.art
            app.art = Self.normalizedIconReference(old)
            if app.art != old { archivedIPAs[key] = app; archivedChanged = true }
        }
        if savedChanged { persist() }
        if pendingChanged { persistUpdates() }
        if archivedChanged { persistArchived() }
    }

    /// Last resort for an icon whose file was already gone: read it out of the
    /// IPA that is still in Documents. Runs on launch after the library loads.
    func repairMissingIcons() async {
        func isMissing(_ app: AppItem) -> Bool {
            if app.options.iconPath != nil { return false }
            guard let art = app.art, !art.isEmpty else { return true }
            if art.hasPrefix(InstallOptions.extractedIconPrefix) {
                let name = String(art.dropFirst(InstallOptions.extractedIconPrefix.count))
                return InstallOptions.extractedIconURL(named: name) == nil
            }
            // Network icons and assets are not local files to repair.
            return art.hasPrefix("/") && !FileManager.default.fileExists(atPath: art)
        }
        func icon(for app: AppItem) async -> String? {
            guard let raw = app.localPath else { return nil }
            let path = Self.currentPath(for: raw) ?? raw
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            guard let icon = await DeviceService.shared.ipaInfo(path: path)?.icon, !icon.isEmpty else { return nil }
            return icon
        }

        var savedChanged = false
        for app in saved.filter(isMissing) {
            guard let icon = await icon(for: app) else { continue }
            guard let index = saved.firstIndex(where: { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }) else { continue }
            saved[index].art = icon
            savedChanged = true
        }
        var pendingChanged = false
        for key in Array(pendingUpdates.keys) {
            guard let app = pendingUpdates[key], isMissing(app), let icon = await icon(for: app) else { continue }
            guard pendingUpdates[key] != nil else { continue }
            pendingUpdates[key]?.art = icon
            pendingChanged = true
        }
        var archivedChanged = false
        for key in Array(archivedIPAs.keys) {
            guard let app = archivedIPAs[key], isMissing(app), let icon = await icon(for: app) else { continue }
            guard archivedIPAs[key] != nil else { continue }
            archivedIPAs[key]?.art = icon
            archivedChanged = true
        }
        if savedChanged { persist() }
        if pendingChanged { persistUpdates() }
        if archivedChanged { persistArchived() }
    }

    private func applyPendingUpdates() {
        var fresh = apps
        for index in fresh.indices {
            fresh[index].update = pendingUpdates[fresh[index].bundle]?.version
        }
        apps = fresh
    }

    private func removeSaved(_ app: AppItem) {
        saved.removeAll { $0.id == app.id || ($0.localPath != nil && $0.localPath == app.localPath) }
        persist()
    }

    /// The app container path can change while its Documents files are kept.
    /// Find the IPA by name in the current Documents folder before giving up.
    private static func currentPath(for path: String) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) { return path }
        let name = URL(fileURLWithPath: path).lastPathComponent
        for folder in [URL.documentsDirectory, URL.documentsDirectory.appending(path: "Downloads")] {
            let candidate = folder.appending(path: name).path
            if fm.fileExists(atPath: candidate) { return candidate }
        }
        return nil
    }

    private func pruneMissing() {
        var savedChanged = false
        for index in saved.indices {
            guard let path = saved[index].localPath else { continue }
            if let fresh = Self.currentPath(for: path), fresh != path {
                saved[index].localPath = fresh
                savedChanged = true
            }
        }
        let before = saved.count
        saved.removeAll { app in
            guard let path = app.localPath else { return false }
            return !FileManager.default.fileExists(atPath: path)
        }
        if saved.count != before || savedChanged { persist() }
        var archivedChanged = false
        for key in Array(archivedIPAs.keys) {
            guard let path = archivedIPAs[key]?.localPath else { continue }
            if let fresh = Self.currentPath(for: path), fresh != path {
                archivedIPAs[key]?.localPath = fresh
                archivedChanged = true
            }
        }
        let archivedBefore = archivedIPAs.count
        archivedIPAs = archivedIPAs.filter { _, app in
            guard let path = app.localPath else { return false }
            return FileManager.default.fileExists(atPath: path)
        }
        if archivedIPAs.count != archivedBefore || archivedChanged { persistArchived() }
    }

    /// Writes and flushes right away. The restart button panics the kernel,
    /// which does not give UserDefaults time to save a pending change later.
    private func store(_ data: Data, for key: String) {
        defaults.set(data, forKey: key)
        defaults.synchronize()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        store(data, for: Self.savedKey)
    }

    private func persistUpdates() {
        guard let data = try? JSONEncoder().encode(pendingUpdates) else { return }
        store(data, for: Self.updatesKey)
    }

    private func persistMemory() {
        guard let data = try? JSONEncoder().encode(optionMemory) else { return }
        store(data, for: Self.optionMemoryKey)
    }

    private func persistArchived() {
        guard let data = try? JSONEncoder().encode(archivedIPAs) else { return }
        store(data, for: Self.archivedKey)
    }

    private func persistWaiting() {
        guard let waiting, let data = try? JSONEncoder().encode(waiting) else {
            defaults.removeObject(forKey: Self.waitingKey)
            defaults.synchronize()
            return
        }
        store(data, for: Self.waitingKey)
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String, defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Cleans orphaned `.importing_*` staging files and stale `Inbox` / `tmp/*-Inbox` copies older than 1 hour.
    static func cleanupStaleInboxArtifacts() {
        let fm = FileManager.default
        let docs = URL.documentsDirectory
        if let docEntries = try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) {
            for entry in docEntries where entry.lastPathComponent.hasPrefix(".importing_") {
                try? fm.removeItem(at: entry)
            }
        }
        let oneHourAgo = Date().addingTimeInterval(-60 * 60)
        let inbox = docs.appending(path: "Inbox")
        if let inboxItems = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for item in inboxItems {
                if let date = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   date < oneHourAgo {
                    try? fm.removeItem(at: item)
                }
            }
            if (try? fm.contentsOfDirectory(atPath: inbox.path))?.isEmpty == true {
                try? fm.removeItem(at: inbox)
            }
        }
        let tmp = URL.temporaryDirectory
        if let tmpEntries = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for entry in tmpEntries where entry.lastPathComponent.hasSuffix("-Inbox") {
                if let date = try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   date < oneHourAgo {
                    try? fm.removeItem(at: entry)
                }
            }
        }
    }

    /// Removes a temporary copy created by UIKit's `asCopy` picker once its bytes have been consumed.
    nonisolated static func removeIfTemporary(_ url: URL) {
        let tmpPath = URL.temporaryDirectory.standardizedFileURL.path
        let target = url.standardizedFileURL.path
        guard target.hasPrefix(tmpPath + "/") else { return }
        try? FileManager.default.removeItem(atPath: target)
    }

    /// Imports an `.ipa` from a file picker or share sheet into `Documents/`, validating it before replacing any existing copy.
    nonisolated static func importIPA(from url: URL, accessed: Bool) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                throw IPAImportError.copyFailed("Documents directory unavailable")
            }
            let docsPath = docs.standardizedFileURL.path
            let inboxPath = docs.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.path
            let tmpPath = URL.temporaryDirectory.standardizedFileURL.path
            let srcPath = url.standardizedFileURL.path
            let isOwnedInbox = srcPath.hasPrefix(tmpPath + "/") || srcPath.hasPrefix(inboxPath + "/")
            defer {
                if isOwnedInbox && fm.fileExists(atPath: srcPath) {
                    try? fm.removeItem(atPath: srcPath)
                }
            }

            let isAlreadyInDocs = srcPath.hasPrefix(docsPath + "/") && !srcPath.hasPrefix(inboxPath + "/")
            var name = url.lastPathComponent
            if name.lowercased().hasSuffix(".ipa.zip") {
                name = String(name.dropLast(4))
            } else if name.lowercased().hasSuffix(".zip") {
                name = String(name.dropLast(4)) + ".ipa"
            } else if !name.lowercased().hasSuffix(".ipa") {
                name += ".ipa"
            }
            name = name
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
            if name.isEmpty || name == ".ipa" {
                name = "Imported-\(UUID().uuidString.prefix(8)).ipa"
            }
            let dest = docs.appendingPathComponent(name)
            if isAlreadyInDocs && srcPath == dest.standardizedFileURL.path {
                guard DeviceService.isValidIPAFile(srcPath) else {
                    throw IPAImportError.notAnIPA
                }
                return dest
            }

            let staging = docs.appendingPathComponent(".importing_\(UUID().uuidString).part")
            defer { try? fm.removeItem(at: staging) }

            if isOwnedInbox {
                do {
                    try fm.moveItem(at: url, to: staging)
                } catch {
                    do {
                        try fm.copyItem(at: url, to: staging)
                    } catch {
                        throw IPAImportError.copyFailed(error.localizedDescription)
                    }
                }
            } else {
                var coordError: NSError?
                var transferError: Error?
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
                    do {
                        try fm.copyItem(at: readURL, to: staging)
                    } catch {
                        transferError = error
                    }
                }
                if let error = coordError ?? transferError {
                    throw IPAImportError.copyFailed(error.localizedDescription)
                }
            }

            guard DeviceService.isValidIPAFile(staging.path) else {
                throw IPAImportError.notAnIPA
            }
            do {
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try fm.moveItem(at: staging, to: dest)
            } catch {
                throw IPAImportError.copyFailed(error.localizedDescription)
            }
            syncFileToDisk(dest)
            return dest
        }.value
    }
}


nonisolated enum IPAImportError: LocalizedError {
    case unreadable
    case notAnIPA
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: "Save it to your iPhone in the Files app and pick it again"
        case .notAnIPA: "That file is not a valid IPA package"
        case .copyFailed(let detail): "Couldn't copy that file (\(detail))"
        }
    }
}


/// Flushes a just-copied IPA and its folder, so a kernel panic restart right
/// after adding it cannot leave the library pointing at a missing file.
nonisolated func syncFileToDisk(_ url: URL) {
    let fd = open(url.path, O_RDONLY)
    if fd >= 0 {
        fsync(fd)
        close(fd)
    }
    let dir = url.deletingLastPathComponent()
    let dfd = open(dir.path, O_RDONLY)
    if dfd >= 0 {
        fsync(dfd)
        close(dfd)
    }
}
