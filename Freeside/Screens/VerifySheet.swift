import SwiftUI

struct VerifySheet: View {
    var body: some View {
        FittedSheet { AccessRun() }
    }
}

/// Starts device access. On its own it ends with "ready". On the way to installing an app it goes on by itself.
struct AccessRun: View {
    /// What is waiting for it, such as "Dune installs".
    var waiting: String?
    var then: (() -> Void)?
    /// The iPhone restarts because starting failed.
    var restarting: (() -> Void)?
    @Environment(Device.self) private var device

    var body: some View {
        RunView(plan: RunPlan(
            command: "start",
            steps: [
                .init(title: String(localized: "Checking device"), icon: "phone"),
                .init(title: String(localized: "Starting service"), icon: "access"),
                .init(title: String(localized: "Applying settings"), icon: "options")
            ],
            finish: String(localized: "Ready"),
            weakStep: 2,
            running: String(localized: "Preparing your iPhone"),
            line: String(localized: "This can take a few minutes"),
            hint: waiting.map { String(format: String(localized: "%@ right after that"), $0) },
            done: String(localized: "Your iPhone is ready"),
            doneLine: String(localized: "This lasts until you restart it"),
            failed: String(localized: "Device access couldn't start"),
            next: waiting.map { String(format: String(localized: "%@ now"), $0) },
            operation: { progress in
                try await device.verify(progress: progress)
            }
        )) { event in
            switch event {
            case .began:
                device.verification = .running
                device.profile = .running
            case .failed:
                device.verification = .failed
                device.compatibility = .failed
                device.profile = .failed
            case .stopped:
                if device.verification == .running {
                    device.verification = .needsVerification
                    device.compatibility = .needsVerification
                    device.profile = .needsVerification
                }
            case .done:
                device.verification = .ready
                device.compatibility = .ready
                device.profile = device.expiryNeedsReboot ? .needsRestart : .ready
                device.lastVerified = String(localized: "Just now")
            case .next:
                then?()
            case .restarting:
                restarting?()
            }
        }
    }
}
