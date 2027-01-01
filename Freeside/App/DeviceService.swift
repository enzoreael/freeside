import Foundation
import UIKit
import Darwin

/// Errors surfaced by the local device service.
enum DeviceServiceError: LocalizedError {
    case busy
    case profileUnavailable
    case exploitFailed(Int32)
    case patchFailed(Int32)
    case installFailed(Int32)
    case installFailedDetail(Int32, String)
    case notVerified
    case missingFile
    case downloadFailed
    case invalidIPA

    var errorDescription: String? {
        switch self {
        case .busy:
            return "A check is already running"
        case .profileUnavailable:
            return "This iPhone or iOS version isn't supported yet"
        case .exploitFailed(let code):
            return "The local service couldn't start (code \(code))"
        case .patchFailed(let code):
            return "Compatibility settings couldn't be applied (code \(code))"
        case .installFailed(-20):
            return "This Freeside build has no signing identity. Build it from source or add signing assets to Freeside's folder"
        case .installFailedDetail(let code, let detail):
            return Self.installMessage(code: code, detail: detail)
        case .installFailed(let code):
            return "The app couldn't be installed (code \(code))"
        case .notVerified:
            return "Start Device Access on Home before installing apps"
        case .missingFile:
            return "That file is no longer available"
        case .downloadFailed:
            return "The download didn't finish"
        case .invalidIPA:
            return "That file isn't a valid IPA"
        }
    }

    /// Turns the installer's raw MI error into a useful, copyable explanation.
    static func installMessage(code: Int32, detail: String) -> String {
        let raw = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.lowercased().contains("unzip failed") || raw.lowercased().contains("not a valid ipa") {
            return "This file isn't a valid IPA. The download may have returned a web page or the file is incomplete. Try another source or copy. \(raw)"
        }
        if code == -20 {
            return "No signing certificate or profile is available. Add or create one first. \(raw)"
        }
        if raw.contains("does not match installed application's application-identifier") || raw.contains("Code=64") {
            return "An app with this Bundle ID is already installed and was signed with a different signing identity. Freeside couldn't keep its data while replacing it. Free up some space and try again, or change the Bundle ID in Install options."
        }
        if raw.contains("0xe8008015") || raw.contains("A valid provisioning profile for this executable was not found") {
            return "The signing profile doesn't match the current certificate or doesn't allow this app's App ID. Create or import a profile made with the current certificate; once one works, Freeside reuses it for other apps too. Full details are in Logs. \(raw)"
        }
        if raw.contains("Failed to verify code signature") {
            return "iOS rejected the signed app's code signature. Details: \(raw)"
        }
        if raw.isEmpty { return "The app couldn't be installed (code \(code))" }
        return "The app couldn't be installed (code \(code)): \(raw)"
    }
}

/// Small thread-safe box used to hand a background result back to the main actor.
nonisolated final class AsyncBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?

    func set(_ newValue: T) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> T? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Thin wrapper around the local engine. All engine calls are serialized on a
/// private background queue; UI code only calls the async methods here.
@MainActor
final class DeviceService {
    static let shared = DeviceService()

    private let queue = DispatchQueue(label: "com.freeside.engine", qos: .userInitiated)
    private(set) var prepared = false
    private(set) var lastInstalledBundleID: String?
    private(set) var expiryNeedsReboot = false
    private var preparing = false
    /// The compatibility patches from `ds_prepare_all` were applied.
    private var patchesApplied = false

    private init() {
        ds_set_ui_mode(1)
        DeviceService.seedFallbackProfile()
    }

    // MARK: - Engine queue helper

    nonisolated static func diag(_ message: String) {
        message.withCString { ds_diag_log($0) }
    }

    /// Runs work on the engine queue. With `carrier` the kernel socket carrier
    /// is reopened just for the work and closed again right after, so the
    /// fragile socket is never left open while the app sits idle. If iOS kills
    /// the app while idle there is no carrier in the kernel to panic on.
    nonisolated private static func onQueue<T: Sendable>(_ queue: DispatchQueue,
                                                          carrier: Bool = false,
                                                          _ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                if carrier {
                    ds_clear_carrier_suspension()
                    let resumeRC = ds_resume_carrier()
                    if resumeRC != 0 {
                        diag("carrier resume failed rc=\(resumeRC)")
                    }
                }
                let result = work()
                if carrier {
                    ds_suspend_carrier()
                    if ds_carrier_active() {
                        diag("carrier suspend FAILED: still active after close")
                    }
                }
                continuation.resume(returning: result)
            }
        }
    }

    /// Sleeps without reacting to task cancellation, so a background install
    /// finishes even after its sheet is closed.
    nonisolated static func pause(_ milliseconds: Int) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
                continuation.resume()
            }
        }
    }

    /// An IPA is a ZIP archive. A downloaded HTML page or a partial file can
    /// have the .ipa name, so check the local header and the end record before
    /// handing it to the signer.
    nonisolated static func isValidIPAFile(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 64 else { return false }
        try? handle.seek(toOffset: 0)
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
        guard Array(head) == [0x50, 0x4b, 0x03, 0x04] else { return false }
        let tailLength = Int(min(end, 65557))
        try? handle.seek(toOffset: end - UInt64(tailLength))
        guard let tail = try? handle.read(upToCount: tailLength), tail.count >= 22 else { return false }
        return tail.range(of: Data([0x50, 0x4b, 0x05, 0x06])) != nil
    }

    // MARK: - Offline profile fallback

    /// Copies the bundled signed offsets profile into the cache when there is
    /// no cached profile yet for this exact machine + build. The updater can
    /// still replace it with a newer signed profile when online.
    nonisolated static func seedFallbackProfile() {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let dir = caches.appendingPathComponent("offsets_profiles", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let machine = String(cString: lara_profile_current_machine())
        let build = String(cString: lara_profile_current_build())
        let profileURL = dir.appendingPathComponent("\(machine)-\(build).signed.v4.json")
        if fm.fileExists(atPath: profileURL.path) { return }

        guard let fallback = Bundle.main.url(forResource: "offset_profile_fallback", withExtension: "json"),
              let data = try? Data(contentsOf: fallback),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["machine"] as? String) == machine,
              (obj["build"] as? String) == build else { return }

        guard (try? data.write(to: profileURL, options: .atomic)) != nil else { return }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let now = Int(Date().timeIntervalSince1970)
        let meta = "v=2\napp=\(version)(\(number))\nfetched=\(now)\nttl=604800\n"
        try? meta.write(to: dir.appendingPathComponent("\(machine)-\(build).meta"),
                        atomically: true, encoding: .utf8)
    }

    // MARK: - Verify / prepare

    /// Runs the per-boot preparation: validates the signed profile, starts the
    /// local service, and applies the signing/install compatibility settings.
    func prepare(progress: @escaping @MainActor (Int) -> Void) async throws {
        if preparing { throw DeviceServiceError.busy }
        preparing = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            preparing = false
            UIApplication.shared.isIdleTimerDisabled = false
        }

        let engineReady = await DeviceService.onQueue(queue) { ds_is_ready() }
        // The exploit and the kernel patches stay in the kernel until a reboot.
        // Pressing Start again while this process still has the engine must
        // never run ds_run a second time: that is what crashed the app.
        if engineReady {
            prepared = true
            progress(0)
            progress(1)
            if patchesApplied {
                let status = await DeviceService.onQueue(queue) { ds_expiry_pref_status() }
                expiryNeedsReboot = (status == 0)
                progress(2)
                progress(3)
                return
            }
            progress(2)
            // Retry only the settings; this is idempotent and never tears down
            // the live engine, so Panic keeps working even if they fail.
            let patchRC = await DeviceService.onQueue(queue, carrier: true) { ds_prepare_all() }
            let status = await DeviceService.onQueue(queue) { ds_expiry_pref_status() }
            expiryNeedsReboot = (status == 0)
            progress(3)
            if patchRC != 0 { throw DeviceServiceError.patchFailed(patchRC) }
            patchesApplied = true
            return
        }

        progress(0)
        let profileOK = await DeviceService.onQueue(queue) { () -> Bool in
            DeviceService.seedFallbackProfile()
            _ = RemoteProfileUpdater.shared.ensureProfileForStartup()
            offsets_init()
            init_offsets()
            _ = lara_profile_init(nil, nil)
            return lara_profile_ready()
        }
        guard profileOK else { throw DeviceServiceError.profileUnavailable }

        progress(1)
        // Starting in the foreground must not inherit a suspension left over
        // from backgrounding: that forced the ANE-direct fallback instead of
        // the stable socket carrier.
        _ = await DeviceService.onQueue(queue) { ds_clear_carrier_suspension() }
        let runRC = await DeviceService.onQueue(queue) { ds_run() }
        guard runRC == 0 && ds_is_ready() else {
            // No engine to keep; clean up a partial start.
            _ = await DeviceService.onQueue(queue) { ds_fini() }
            throw DeviceServiceError.exploitFailed(runRC)
        }
        // From here the engine is alive and Panic must stay possible, so do
        // not call ds_fini when a compatibility patch fails.
        prepared = true
        patchesApplied = false
        progress(2)
        let patchRC = await DeviceService.onQueue(queue, carrier: true) { ds_prepare_all() }
        let status = await DeviceService.onQueue(queue) { ds_expiry_pref_status() }
        expiryNeedsReboot = (status == 0)
        progress(3)
        if patchRC != 0 {
            throw DeviceServiceError.patchFailed(patchRC)
        }
        patchesApplied = true
        let _: Void = await DeviceService.onQueue(queue) {
            malloc_zone_pressure_relief(nil, 0)
            ds_log_footprint("prepared")
        }
        let foundUDID: String? = await DeviceService.onQueue(queue) {
            guard let raw = ds_device_udid() else { return nil }
            let value = String(cString: raw)
            return value.isEmpty ? nil : value
        }
        if let foundUDID { DeviceService.cachedUDID = foundUDID }
    }

    // MARK: - Install / uninstall

    /// Absolute paths of the tweak files chosen for an app. The files live in
    /// Documents/Tweaks so they keep working after the app is closed.
    nonisolated static func tweakPaths(for options: InstallOptions) -> [String] {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return [] }
        let dir = docs.appendingPathComponent("Tweaks", isDirectory: true)
        return options.tweaks
            .map { dir.appendingPathComponent($0).path }
            .filter { fm.fileExists(atPath: $0) }
    }

    /// App ID (team prefix removed) of the provisioning profile Freeside will
    /// use to sign the next app. Empty for wildcard or missing profiles.
    nonisolated static func signingProfileAppID() -> String {
        String(cString: ds_signing_profile_app_id())
    }

    /// Team identifier of the selected provisioning profile.
    nonisolated static func signingProfileTeamID() -> String {
        String(cString: ds_signing_profile_team_id())
    }

    /// This iPhone's UDID, when MobileGestalt gives it to the app. It may only
    /// answer after the sandbox escape in Device Access, so remember it then.
    nonisolated(unsafe) static var cachedUDID: String?
    nonisolated static var deviceUDID: String? {
        if let cached = cachedUDID { return cached }
        guard let raw = ds_device_udid() else { return nil }
        let value = String(cString: raw)
        if !value.isEmpty { cachedUDID = value }
        return value.isEmpty ? nil : value
    }

    /// Tells the engine which install options to apply to the next install.
    nonisolated static func applyInstallOptions(_ options: InstallOptions) {
        let paths = tweakPaths(for: options)
        let strings = paths.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        let pointers: [UnsafePointer<CChar>?] = strings.map { UnsafePointer($0) }
        let icon = options.iconPath ?? ""
        // With an explicit App ID profile, use profile App ID makes the app's
        // Bundle ID match its Signed App ID so system lookups find the app.
        let profileID = options.matchesProfileAppID ? signingProfileAppID() : ""
        let bundle = profileID.isEmpty ? options.bundle : profileID
        options.name.withCString { name in
            bundle.withCString { bundle in
                options.version.withCString { version in
                    icon.withCString { iconC in
                        pointers.withUnsafeBufferPointer { buffer in
                            ds_set_install_options(
                                name, bundle, version, iconC,
                                buffer.baseAddress, Int32(buffer.count),
                                options.removesExtensions ? 1 : 0,
                                options.removesWatchApps ? 1 : 0,
                                options.sharesFiles ? 1 : 0,
                                options.allowsOlder ? 1 : 0,
                                options.removesSupportedDevices ? 1 : 0,
                                options.spoofsAppID ? 1 : 0
                            )
                        }
                    }
                }
            }
        }
    }

    /// Signs and installs an IPA that is already on disk. Returns the installed
    /// bundle identifier.
    @discardableResult
    func install(path: String, options: InstallOptions, profilePath: String = "", replacingBundleID: String = "",
                 progress: @escaping @MainActor (Int) -> Void) async throws -> String {
        guard prepared else { throw DeviceServiceError.notVerified }
        guard FileManager.default.fileExists(atPath: path) else { throw DeviceServiceError.missingFile }
        guard Self.isValidIPAFile(path) else { throw DeviceServiceError.invalidIPA }

        // A previous install leaves its last stage in the engine. Clear it on
        // the engine queue before starting this one, or the poll loop below can
        // show that old "installing" stage and then jump back to preparing.
        _ = await DeviceService.onQueue(queue) { ds_reset_stage() }
        progress(0)
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        let box = AsyncBox<Int32>()
        let optionsCopy = options
        queue.async {
            DeviceService.diag("install begin \(URL(fileURLWithPath: path).lastPathComponent)")
            ds_clear_carrier_suspension()
            let resumeRC = ds_resume_carrier()
            if resumeRC != 0 {
                DeviceService.diag("install carrier resume failed rc=\(resumeRC)")
                box.set(-101)
                return
            }
            ds_set_signing_profile_path(profilePath)
            replacingBundleID.withCString { ds_set_replace_bundle_id($0) }
            DeviceService.applyInstallOptions(optionsCopy)
            let rc = path.withCString { ds_ipa_install_path($0) }
            ds_set_replace_bundle_id("")
            ds_set_signing_profile_path("")
            ds_suspend_carrier()
            ds_log_footprint("installed")
            box.set(rc)
        }

        var lastStage = -1
        var ticks = 0
        while box.get() == nil {
            let stage = Int(ds_get_stage())
            // The install only moves forward; ignore the idle marker and any
            // late value from an earlier run.
            if stage >= 0, stage > lastStage {
                lastStage = stage
                progress(min(stage, 3))
            }
            // Keep the polling loop responsive without busy-waiting.
            await DeviceService.pause(120)
            ticks += 1
            if ticks > 3000 { break }
        }

        let rc = box.get() ?? -1
        if rc != 0 {
            let detail = String(cString: ds_last_install_error())
            DeviceService.diag("install failed rc=\(rc) detail=\(detail)")
            if !detail.isEmpty {
                throw DeviceServiceError.installFailedDetail(rc, detail)
            }
            throw DeviceServiceError.installFailed(rc)
        }
        let bundleID = String(cString: ds_last_installed_bundle_id())
        lastInstalledBundleID = bundleID
        progress(3)
        return bundleID
    }

    /// Downloads a source IPA into the app's Documents/Downloads folder.
    func downloadIPA(from url: URL, suggestedName: String? = nil) async throws -> String {
        let result: (URL, URLResponse)
        do {
            result = try await URLSession.shared.download(from: url)
        } catch {
            throw DeviceServiceError.downloadFailed
        }
        let fm = FileManager.default
        if let http = result.1 as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? fm.removeItem(at: result.0)
            throw DeviceServiceError.invalidIPA
        }
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw DeviceServiceError.downloadFailed
        }
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var name = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { name = result.1.suggestedFilename ?? url.lastPathComponent }
        if name.isEmpty { name = "download.ipa" }
        if !name.lowercased().hasSuffix(".ipa") { name += ".ipa" }
        let safe = name
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let dest = dir.appendingPathComponent(safe)
        try? fm.removeItem(at: dest)
        do {
            try fm.moveItem(at: result.0, to: dest)
        } catch {
            throw DeviceServiceError.downloadFailed
        }
        guard Self.isValidIPAFile(dest.path) else {
            try? fm.removeItem(at: dest)
            throw DeviceServiceError.invalidIPA
        }
        syncFileToDisk(dest)
        return dest.path
    }

    func uninstall(bundleID: String) async -> Bool {
        guard prepared else {
            DeviceService.diag("uninstall skipped: Device Access isn't running")
            return false
        }
        // Uninstall restores installd's strings first, which needs the carrier.
        DeviceService.diag("uninstall begin \(bundleID)")
        let rc = await DeviceService.onQueue(queue, carrier: true) {
            bundleID.withCString { ds_uninstall_app($0) }
        }
        DeviceService.diag("uninstall done rc=\(rc)")
        return rc == 0
    }

    func openApp(bundleID: String) {
        queue.async {
            bundleID.withCString { _ = ds_open_app($0) }
        }
    }

    /// Restarts SpringBoard. Returns false when the request was refused.
    func respring() async -> Bool {
        let rc = await DeviceService.onQueue(queue) { ds_respring() }
        return rc == 0
    }

    /// Forces a kernel panic. When it works the phone restarts before this returns.
    /// If this app process no longer has kernel R/W (for example right after a
    /// relaunch), the service is brought up first so Panic still works.
    func forcePanic() async -> Bool {
        // A kernel panic leaves no time for a later defaults flush.
        UserDefaults.standard.synchronize()
        let ready = await DeviceService.onQueue(queue) { ds_is_ready() }
        if !ready {
            let profileOK = await DeviceService.onQueue(queue) { () -> Bool in
                DeviceService.seedFallbackProfile()
                _ = RemoteProfileUpdater.shared.ensureProfileForStartup()
                offsets_init()
                init_offsets()
                _ = lara_profile_init(nil, nil)
                return lara_profile_ready()
            }
            guard profileOK else { return false }
            _ = await DeviceService.onQueue(queue) { ds_clear_carrier_suspension() }
            let runRC = await DeviceService.onQueue(queue) { ds_run() }
            guard runRC == 0 && ds_is_ready() else {
                _ = await DeviceService.onQueue(queue) { ds_fini() }
                return false
            }
            prepared = true
            patchesApplied = false
        }
        let rc = await DeviceService.onQueue(queue, carrier: true) { ds_panic() }
        return rc == 0
    }

    func installedApps() async -> [AppItem] {
        // Listing apps only reads LaunchServices and Info.plist files. It needs
        // no kernel carrier, so it runs while the carrier stays closed.
        let json = await DeviceService.onQueue(queue) { () -> String in
            ds_log_footprint("apps begin")
            // Hand freed pages back before building the app list.
            malloc_zone_pressure_relief(nil, 0)
            let result: String
            if let ptr = ds_installed_apps_json() {
                result = String(cString: ptr)
                free(ptr)
            } else {
                result = "[]"
            }
            ds_log_footprint("apps end")
            return result
        }
        guard let data = json.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return rows.compactMap { row in
            guard let bundle = row["bundleID"] as? String, !bundle.isEmpty else { return nil }
            let name = row["name"] as? String ?? bundle
            let version = row["version"] as? String ?? ""
            let icon = row["icon"] as? String ?? ""
            let path = row["path"] as? String ?? ""
            let sideloaded = row["sideloaded"] as? Bool ?? false
            let freeside = row["freeside"] as? Bool ?? false
            let appID = row["appID"] as? String ?? ""
            let minimum = row["minimum"] as? String ?? ""
            return AppItem(name: name, bundle: bundle, art: icon.isEmpty ? nil : icon,
                           version: version, size: nil,
                           minimum: minimum.isEmpty ? nil : minimum,
                           build: row["build"] as? String ?? "",
                           teamID: row["teamID"] as? String ?? "",
                           profileName: row["profileName"] as? String ?? "",
                           profileUUID: row["profileUUID"] as? String ?? "",
                           profileExpiry: row["profileExpiry"] as? String ?? "",
                           installed: true,
                           sideloaded: sideloaded, freesideInstalled: freeside,
                           signedAppID: appID, download: nil, localPath: path, bundlePath: path)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Data container path of an installed app, from LaunchServices' application
    /// proxy. Works without kernel carrier; reading the files needs Device Access.
    func appDataPath(bundleID: String) async -> String? {
        await DeviceService.onQueue(queue) { () -> String? in
            guard let raw = bundleID.withCString({ ds_app_data_path($0) }) else { return nil }
            defer { free(raw) }
            let path = String(cString: raw)
            return path.isEmpty ? nil : path
        }
    }

    /// Reads the app's name, bundle ID, version, minimum iOS and icon out of an
    /// IPA. Runs on the engine queue but needs no kernel carrier.
    func ipaInfo(path: String) async -> IPAInfo? {
        let json = await DeviceService.onQueue(queue) { () -> String in
            guard let ptr = ds_ipa_info_json(path) else { return "" }
            defer { free(ptr) }
            return String(cString: ptr)
        }
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return IPAInfo(
            name: obj["name"] as? String ?? "",
            bundle: obj["bundle"] as? String ?? "",
            version: obj["version"] as? String ?? "",
            build: obj["build"] as? String ?? "",
            minimum: obj["minimum"] as? String ?? "",
            icon: obj["icon"] as? String
        )
    }

    // MARK: - Lifecycle

    /// True while the local service or its kernel carrier is alive, even when
    /// preparation failed. Leaving an active carrier behind a failed state
    /// panics the phone as soon as iOS suspends or kills the app.
    nonisolated static func engineAlive() -> Bool {
        ds_is_ready() || ds_carrier_active()
    }

    /// Closes the kernel carrier before iOS can suspend or kill the app.
    func suspendForBackground() {
        guard prepared || Self.engineAlive() else { return }
        queue.async { ds_suspend_carrier() }
    }

    /// Checks that the exploit context survived a trip to the background. The
    /// carrier stays closed while idle and is reopened only for real work.
    func resumeFromForeground() async -> Bool {
        guard prepared || Self.engineAlive() else { return false }
        return await DeviceService.onQueue(queue) { ds_is_ready() }
    }
}

/// What an IPA says about itself, read on the phone before installing.
struct IPAInfo: Sendable {
    var name: String
    var bundle: String
    var version: String
    var build: String
    var minimum: String
    var icon: String?
}
