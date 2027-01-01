import Foundation

/// An invented Apple ID and invented profiles, to look at the design without signing in anywhere.
///
/// Only in debug builds, and only when one of these start arguments is there. Everything else is real.
nonisolated enum Samples {
    static let isOn: Bool = {
        #if DEBUG
        let arguments = ["-sample-account", "-apple-id", "-apple-name", "-app-ids-left", "-paid", "-servers", "-pairing", "-certificates", "-signing-ready", "-signing-preview"]
        return ProcessInfo.processInfo.arguments.contains(where: arguments.contains)
        #else
        return false
        #endif
    }()
}


/// Placeholders used only by the DEBUG sample account.
nonisolated enum MockSigningProfile {
    static let teamID = "ABCDE12345"
    static let appID = "com.example.dune.ABCDE12345"
}

extension Sample {
    static func name(for appID: String) -> String {
        apps.first { $0.bundle == appID || appID.hasPrefix($0.bundle + ".") }?.name ?? appID
    }
}
