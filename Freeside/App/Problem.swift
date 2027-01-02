import Foundation

/// Everything that can go wrong while something runs, in words anyone understands.
/// Each one says what happened and the way out, and its button leads there.
///
/// Map every error of the engine to one of these. Put the technical text in the log, never on screen.
enum Problem: String, CaseIterable, Hashable {
    case certificateExpired, certificateRevoked, certificatePassword, certificateLimit
    case profileExpired, profileMismatch, bundleInUse, signingMissing
    case brokenFile, needsNewerSystem, otherDevices
    case noSpace, offline, tookTooLong, accessStopped
    case accessFailed, accessKeepsFailing, deviceNotSupported
    /// While Apple creates a profile.
    case otherAppleID, appLimit, appleTerms, signedOut, appIDTaken, unknownIPhone, appleBusy
    /// An app from someone else has this ID. Known before in most cases, then nothing starts at all.
    case takenID
    case unknown

    /// Where the main button of the failed sheet leads. Without one it is "Try again".
    enum Fix: Hashable {
        case signing, options, access, restart, account, terms, signIn, pair, taken

        var title: String {
            switch self {
            case .signing: String(localized: "Open Signing")
            case .options: String(localized: "Install options")
            case .access: String(localized: "Start Device Access")
            case .restart: String(localized: "Restart iPhone")
            case .account: String(localized: "Use another Apple ID")
            case .terms: String(localized: "Open Apple's website")
            case .signIn: String(localized: "Sign in again")
            case .pair: String(localized: "Pair your iPhone")
            case .taken: String(localized: "Update anyway")
            }
        }
    }

    var text: String {
        switch self {
        case .certificateExpired: String(localized: "Your certificate has expired so add a new one")
        case .certificateRevoked: String(localized: "Apple turned off your certificate so add a new one")
        case .certificatePassword: String(localized: "The password of your certificate is wrong so add it again")
        case .certificateLimit: String(localized: "Apple has no certificate slots left for this Apple ID so remove an old certificate on its website first")
        case .profileExpired: String(localized: "Your profile has expired so add a new one")
        case .profileMismatch: String(localized: "Your profile is for another app so turn on Use profile App ID")
        case .bundleInUse: String(localized: "Freeside couldn't replace the app with this Bundle ID and keep its data so free up some space and try again or change the Bundle ID")
        case .signingMissing: String(localized: "This Freeside build has no certificate to sign with so add one first")
        case .brokenFile: String(localized: "This IPA is damaged, incomplete, or the download didn't return an IPA. Try another copy or source")
        case .needsNewerSystem: String(localized: "It was made for a newer iOS so turn on Allow older iOS")
        case .otherDevices: String(localized: "It was made for other devices so turn on Allow any device")
        case .noSpace: String(localized: "Your iPhone is full so free up some space first")
        case .offline: String(localized: "You're offline so check your internet first")
        case .tookTooLong: String(localized: "It took too long so keep Freeside open and try again")
        case .accessStopped: String(localized: "Device access stopped so start it again first")
        case .accessFailed: String(localized: "This happens now and then so just try again")
        case .accessKeepsFailing: String(localized: "Restart your iPhone first and then try again")
        case .deviceNotSupported: String(localized: "Freeside doesn't have the files for this iPhone yet so try again later")
        case .otherAppleID: String(localized: "Your certificate belongs to another Apple ID so sign in with that one")
        case .appLimit: String(localized: "You have no App IDs left this week so try again in a few days")
        case .appleTerms: String(localized: "Apple has new terms so accept them on its website first")
        case .signedOut: String(localized: "Apple signed you out so sign in again")
        case .appIDTaken: String(localized: "This App ID belongs to someone else so choose another one")
        case .unknownIPhone: String(localized: "Apple needs to know which iPhone it's for so pair it first")
        case .takenID: String(localized: "You installed it with another certificate so Freeside has to replace it")
        case .appleBusy: String(localized: "Apple can't be reached right now so try again in a bit")
        case .unknown: String(localized: "Something unexpected happened and the log has the details")
        }
    }

    var fix: Fix? {
        switch self {
        case .certificateExpired, .certificateRevoked, .certificatePassword, .profileExpired, .signingMissing: .signing
        case .certificateLimit: .terms
        case .profileMismatch, .bundleInUse, .needsNewerSystem, .otherDevices: .options
        case .accessStopped: .access
        case .accessKeepsFailing: .restart
        case .otherAppleID: .account
        case .appleTerms: .terms
        case .signedOut: .signIn
        case .unknownIPhone: .pair
        case .takenID: .taken
        default: nil
        }
    }

    /// Trying the same thing again cannot help here.
    var isFinal: Bool { self == .brokenFile || self == .appLimit || self == .takenID }
}

/// An error that already knows which `Problem` to show. The technical text is
/// written to the log, away from the screen.
struct ProblemError: LocalizedError {
    let problem: Problem
    let technical: String
    /// Optional title for a multi-app run, such as one that names the app that failed.
    var title: String?
    /// Optional line shown under the title instead of `problem.text`.
    var line: String?

    var errorDescription: String? { technical }
}

extension Problem {
    /// What the Apple ID part says, for people.
    init(_ error: Error) {
        self = switch error as? AppleIDError {
        case .offline: .offline
        case .signedOut, .wrongPassword, .wrongCode: .signedOut
        case .terms, .locked, .noTeam: .appleTerms
        case .otherAppleID: .otherAppleID
        case .noCertificate: .certificatePassword
        case .appIDLimit: .appLimit
        case .appIDTaken: .appIDTaken
        case .noDeviceID, .badDevice: .unknownIPhone
        case .noAnisette, .anisetteRejected, .busy, .tooManyTries: .appleBusy
        case .tooSlow: .tookTooLong
        case .tooManyCertificates: .certificateLimit
        case .badAppID, .badAnswer, .apple, nil: (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .noSpace : .unknown
        }
    }

    /// Maps any error to the words shown on screen. Engine details only go to the log.
    static func from(_ error: Error) -> Problem {
        if let known = error as? ProblemError { return known.problem }
        if error is AppleIDError { return Problem(error) }
        if let service = error as? DeviceServiceError { return service.problem }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost:
                return .offline
            case NSURLErrorTimedOut:
                return .tookTooLong
            default:
                return .offline
            }
        }
        return .unknown
    }
}

extension DeviceServiceError {
    /// The screen-safe problem that belongs to this engine error.
    var problem: Problem {
        switch self {
        case .busy:
            return .unknown
        case .profileUnavailable:
            return .deviceNotSupported
        case .exploitFailed, .patchFailed:
            return .accessFailed
        case .installFailed(let code):
            return code == -20 ? .signingMissing : .unknown
        case .installFailedDetail(let code, let detail):
            if code == -20 { return .signingMissing }
            return Problem.forInstallDetail(detail)
        case .notVerified:
            return .accessStopped
        case .missingFile:
            return .brokenFile
        case .downloadFailed:
            return .offline
        case .invalidIPA:
            return .brokenFile
        }
    }
}

extension Problem {
    /// Reads the installer's technical detail only to choose a friendly problem.
    static func forInstallDetail(_ detail: String) -> Problem {
        let raw = detail.lowercased()
        if raw.isEmpty { return .unknown }
        if raw.contains("does not match installed application's application-identifier")
            || raw.contains("code=64")
            || raw.contains("application-identifier entitlement") && raw.contains("mismatch") {
            return .takenID
        }
        if raw.contains("0xe8008015")
            || raw.contains("valid provisioning profile for this executable was not found")
            || raw.contains("mismatchedapplicationidentifierentitlement")
            || raw.contains("provisioning profile") && raw.contains("entitlement")
            || raw.contains("application-identifier entitlement") {
            return .profileMismatch
        }
        if raw.contains("expired") {
            return raw.contains("profile") || raw.contains("provision") ? .profileExpired : .certificateExpired
        }
        if raw.contains("revoked") { return .certificateRevoked }
        if raw.contains("password") { return .certificatePassword }
        if raw.contains("no space") || raw.contains("disk full") || raw.contains("enospc") { return .noSpace }
        if raw.contains("timed out") || raw.contains("timeout") { return .tookTooLong }
        if raw.contains("not connected") || raw.contains("offline") || raw.contains("nsurlerrordomain") { return .offline }
        if raw.contains("minimumosversion") || raw.contains("newer version of ios") || raw.contains("requires ios") {
            return .needsNewerSystem
        }
        if raw.contains("supported devices") || raw.contains("device family")
            || raw.contains("not supported on this device") || raw.contains("uidevicefamily") {
            return .otherDevices
        }
        if raw.contains("damaged") || raw.contains("encrypted") || raw.contains("corrupt")
            || raw.contains("failed to unzip") || raw.contains("unzip failed")
            || raw.contains("not a valid ipa") || raw.contains("isn't a valid ipa") {
            return .brokenFile
        }
        return .unknown
    }
}

/// What stands between an app and installing it. Asked before the first step, so nobody waits for an error.
enum Need: Hashable {
    case container(ContainerRuntime.Kind), system, signing, restart, access

    /// Installing and uninstalling need Device Access running. Everything else
    /// is checked before the first step, so an install never starts bound to fail.
    static func first(for device: Device) -> Need? {
        if let kind = ContainerRuntime.kind { return .container(kind) }
        if !device.isOSVersionSupported { return .system }
        if !SigningIdentityStatus.current().ready { return .signing }
        // Starting it again does not help while a restart is pending.
        if device.verification == .needsRestart { return .restart }
        if !device.hasDeviceAccess { return .access }
        return nil
    }
}

/// What can go wrong while adding a certificate or a profile. Shown as a pop-up, right where it happened.
enum SigningProblem: Hashable {
    case notInstalled(String)
    case nothingCameBack
    case unreadable, notSaved
    case wrongCertificateFile, wrongProfileFile
    case wrongPassword
    /// Only the certificate is in the file, or the key belongs to another one.
    case noKey, wrongKey
    case expired

    var title: String {
        switch self {
        case .notInstalled(let store): String(format: String(localized: "%@ isn't on this iPhone"), store)
        case .nothingCameBack: String(localized: "No certificate came back")
        case .unreadable: String(localized: "That file can't be opened")
        case .notSaved: String(localized: "That couldn't be saved")
        case .wrongCertificateFile: String(localized: "That isn't a certificate")
        case .wrongProfileFile: String(localized: "That isn't a profile")
        case .wrongPassword: String(localized: "Wrong password so try again")
        case .noKey: String(localized: "That file has no key in it")
        case .wrongKey: String(localized: "That key belongs to another certificate")
        case .expired: String(localized: "That certificate has expired")
        }
    }

    var text: String {
        switch self {
        case .notInstalled: String(localized: "Get your certificate from another app or pick the file yourself")
        case .nothingCameBack: String(localized: "Open the app and sign in there first. Then try again")
        case .unreadable: String(localized: "Save it to your iPhone in the Files app and pick it again")
        case .notSaved: String(localized: "Your iPhone may be full. Free up some space and try again")
        case .wrongCertificateFile: String(localized: "Pick a file that ends in .p12 or .pem or .key")
        case .wrongProfileFile: String(localized: "Pick a file that ends in .mobileprovision")
        case .wrongPassword: String(localized: "Check it where you exported the certificate and try again")
        case .noKey: String(localized: "Export it again together with its key")
        case .wrongKey: String(localized: "Pick the two files that came together")
        case .expired: String(localized: "Create a new one or pick another file")
        }
    }
}
