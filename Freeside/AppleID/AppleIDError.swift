import Foundation

/// Everything that can go wrong between the password and a finished profile.
///
/// None of these ever carries the password, a code or a token, so all of them can go into the log.
nonisolated enum AppleIDError: Error, Equatable {
    case wrongPassword, wrongCode
    /// Too many tries.
    case tooManyTries
    /// Apple wants something done on its website first, such as unlocking the account.
    case locked
    case offline
    /// Nothing went wrong, it just never came to an end.
    case tooSlow
    /// No anisette source answered. Without that proof Apple does not even look at the password.
    case noAnisette
    /// Apple turns requests away before it reads them (503). Waiting helps, or Apple changed what it wants to know.
    case busy
    /// Apple did not accept the proof of the device.
    case anisetteRejected
    /// The saved session is over, so somebody has to sign in again.
    case signedOut
    case terms
    case noTeam
    /// The certificate Freeside signs with is not from this Apple ID.
    case otherAppleID
    /// Neither a certificate nor its key is there.
    case noCertificate
    /// Apple allows no further certificate until one is revoked.
    case tooManyCertificates
    case appIDLimit
    /// Someone else has registered this ID.
    case appIDTaken
    case badAppID
    /// The UDID of this iPhone is not known. See `DeviceIdentity`.
    case noDeviceID
    case badDevice
    /// Something came back that cannot be read. The text says where, never what.
    case badAnswer(String)
    /// Apple's own number and sentence.
    case apple(Int, String)

    var logText: String {
        switch self {
        case .badAnswer(let place): "unexpected answer from \(place)"
        // Without an address, in case Apple ever writes one into its sentence.
        case .apple(let code, let text): "apple \(code): \(text.split(separator: " ").filter { !$0.contains("@") }.joined(separator: " "))"
        default: "\(self)"
        }
    }
}
