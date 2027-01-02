import SwiftUI
import UIKit

/// zContainer and LiveContainer run guest apps inside another app's sandbox.
/// Freeside needs to be installed directly to start device access and install.
enum ContainerRuntime {
    enum Kind {
        case liveContainer, zContainer, unknown

        var name: String {
            switch self {
            case .liveContainer: "LiveContainer"
            case .zContainer: "zContainer"
            case .unknown: "LiveContainer and zContainer"
            }
        }

        var place: String { self == .unknown ? "another app" : name }

        var notice: String { "Freeside doesn't work inside \(place)\nInstall it with SideStore, AltStore or Zeus" }
    }

    static var kind: Kind? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-zcontainer-preview") { return .zContainer }
        if args.contains("-livecontainer-preview") { return .liveContainer }
        if args.contains("-container-preview") { return .unknown }

        let bundle = Bundle.main.bundlePath
        guard let marker = bundle.range(of: "/Documents/Applications/") else { return nil }
        // Go from .../<host data container>/Documents/Applications/App.app to the host data container.
        let hostData = String(bundle[..<marker.lowerBound])
        let prefs = hostData + "/Library/Preferences"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: prefs)) ?? []
        if files.contains(where: { $0.lowercased().contains("zcontainer") }) { return .zContainer }
        if files.contains(where: { $0.lowercased().contains("livecontainer") }) { return .liveContainer }
        if let meta = NSDictionary(contentsOfFile: hostData + "/.com.apple.mobile_container_manager.metadata.plist"),
           let id = (meta["MCMMetadataIdentifier"] as? String)?.lowercased() {
            if id.contains("zcontainer") { return .zContainer }
            if id.contains("livecontainer") { return .liveContainer }
        }
        return .unknown
    }
}

/// What the phone reports, driven by the local device service.
@Observable
final class Device {
    enum Status {
        case ready, needsVerification, needsRestart, running, failed

        var title: String {
            switch self {
            case .ready: "Running"
            case .needsVerification: "Not Running"
            case .needsRestart: "Restart Needed"
            case .running: "Starting"
            case .failed: "Failed"
            }
        }

        var color: Color {
            switch self {
            case .ready: Palette.good
            // While starting it is still neutral; green only once it finished.
            case .running, .needsVerification: Palette.quiet
            case .needsRestart: Palette.warn
            case .failed: Palette.fail
            }
        }
    }

    var verification: Status = .needsVerification
    var compatibility: Status = .needsVerification
    var profile: Status = .needsVerification
    var developerMode: Status = .ready
    var lastVerified: String = "Never"
    var expiryNeedsReboot = false
    /// Drives the WebKit respring overlay in RootView.
    var showRespring = false

    /// Makes the next progress sheet stop with a problem, so that state can be looked at.
    var failsNext: Problem?

    /// How many starts in a row failed since the last success.
    @ObservationIgnored private var failedStarts = 0
    @ObservationIgnored private let service = DeviceService.shared

    init() {
        #if DEBUG
        failsNext = UserDefaults.standard.string(forKey: "fails").flatMap(Problem.init)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-device-ready") {
            verification = .ready
            compatibility = .ready
            profile = .ready
            lastVerified = "Just now"
        }
        if args.contains("-restart-needed-preview") {
            verification = .ready
            compatibility = .ready
            profile = .needsRestart
            expiryNeedsReboot = true
            lastVerified = "Just now"
        }
        #endif
    }

    var needsVerification: Bool { verification != .ready }

    /// Still true while a restart is pending.
    var isRunning: Bool { verification == .ready || verification == .needsRestart }

    /// True only while Device Access is actually usable for installing,
    /// uninstalling and downloading apps.
    var hasDeviceAccess: Bool { verification == .ready }

    static let supportedRange = "iOS 27.0 to 27.2.1"

    var currentOSVersion: String {
        if let mockOSVersion { return mockOSVersion }
        return UIDevice.current.systemVersion
    }

    /// The kernel build the running phone reports (for example 24A437).
    var currentBuild: String { String(cString: lara_profile_current_build()) }

    /// The name the design screens use.
    var osVersion: String { currentOSVersion }

    var isOSVersionSupported: Bool { Self.isSupported(version: currentOSVersion, build: currentBuild) }

    /// 27.0 is only usable on 24A437, the build the 27.0 libmis patch addresses were derived for.
    static func isSupported(version: String, build: String = String(cString: lara_profile_current_build())) -> Bool {
        let parts = version.split(separator: ".").compactMap { Int($0.prefix(while: \.isNumber)) }
        let current = (parts.count > 0 ? parts[0] : 0, parts.count > 1 ? parts[1] : 0, parts.count > 2 ? parts[2] : 0)
        guard current >= (27, 0, 0) && current <= (27, 2, 1) else { return false }
        if current >= (27, 0, 1) { return true }
        return build == "24A437"
    }

    var verificationTitle: String {
        switch verification {
        case .ready: "Running"
        case .needsVerification: "Not Running"
        case .needsRestart: "Running"
        case .running: "Starting"
        case .failed: "Failed"
        }
    }

    var verificationColor: Color {
        switch verification {
        case .ready, .needsRestart: Palette.good
        // Starting stays gray; it turns green only when the work finished.
        case .running, .needsVerification: Palette.quiet
        case .failed: Palette.fail
        }
    }

    var verificationSign: StatusRow.Sign {
        switch verification {
        case .ready, .needsRestart: .check
        case .running: .spinner
        case .failed: .failed
        case .needsVerification: .none
        }
    }

    var profileTitle: String {
        switch profile {
        case .ready: "Active"
        case .needsRestart: "Restart Needed"
        case .needsVerification: "Not Active"
        case .running: "Checking"
        case .failed: "Failed"
        }
    }

    var profileColor: Color {
        switch profile {
        case .ready: Palette.good
        case .running, .needsVerification: Palette.quiet
        case .needsRestart: Palette.warn
        case .failed: Palette.fail
        }
    }

    var profileSign: StatusRow.Sign {
        switch profile {
        case .ready: .check
        case .needsRestart: .warning
        case .running: .spinner
        case .failed: .failed
        case .needsVerification: .none
        }
    }

    /// Runs device verification and applies the compatibility settings.
    /// Two failed starts in a row suggest the phone itself needs a restart.
    func verify(progress: @escaping @MainActor (Int) -> Void) async throws {
        verification = .running
        compatibility = .running
        profile = .running
        do {
            try await service.prepare(progress: progress)
            let needsReboot = service.expiryNeedsReboot
            expiryNeedsReboot = needsReboot
            verification = .ready
            compatibility = .ready
            profile = needsReboot ? .needsRestart : .ready
            developerMode = .ready
            lastVerified = Date.now.formatted(date: .abbreviated, time: .shortened)
            failedStarts = 0
        } catch {
            verification = .failed
            compatibility = .failed
            profile = .failed
            failedStarts += 1
            let problem: Problem
            if case DeviceServiceError.profileUnavailable = error {
                problem = .deviceNotSupported
            } else {
                problem = failedStarts >= 2 ? .accessKeepsFailing : .accessFailed
            }
            throw ProblemError(problem: problem, technical: error.localizedDescription)
        }
    }

    func resignActive() {
        service.suspendForBackground()
    }

    func becomeActive() {
        // A failed start can still own a suspended carrier. Bring it back
        // before the user retries, so the retry starts from a calm state.
        guard verification == .ready || verification == .failed else { return }
        Task {
            let ok = await service.resumeFromForeground()
            if !ok, verification == .ready {
                verification = .needsVerification
                compatibility = .needsVerification
                profile = .needsVerification
            }
        }
    }

    /// Triggers a SpringBoard respring through the WebKit overlay. If the
    /// respring does not happen, the overlay clears itself again.
    func respring() {
        guard !showRespring else { return }
        showRespring = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            if showRespring { showRespring = false }
        }
    }

    /// Resets the visible state after a restart request. On a real phone the
    /// kernel panic in `DeviceService.forcePanic()` restarts the phone before
    /// this matters; if the request is refused the user can start again.
    func restart() {
        verification = .needsVerification
        compatibility = .needsVerification
        profile = .needsVerification
        lastVerified = "Before the restart"
        expiryNeedsReboot = false
    }

    // MARK: Design preview

    @ObservationIgnored private var mockOSVersion: String?

    var pretendsUnsupported: Bool {
        get { mockOSVersion != nil }
        set { mockOSVersion = newValue ? "26.5" : nil }
    }

    func showRestartNeeded() {
        verification = .ready
        compatibility = .ready
        profile = .needsRestart
        expiryNeedsReboot = true
        lastVerified = "Just now"
    }
}
