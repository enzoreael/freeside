import Foundation
import Security
import Synchronization

/// The certificate Freeside signs with, from the files in Documents that `SigningIdentityStatus` looks for too.
nonisolated enum SigningCertificate {
    enum Problem: Error { case wrongPassword, noKey, unreadable }

    /// The last one that was opened. The screens ask often, and opening it takes a moment.
    private static let last = Mutex<(data: Data, password: String, certificate: Data)?>(nil)

    /// DER. Nil when there is none, or when the password does not fit.
    static func current(in folder: URL = .documentsDirectory, bundle: URL = Bundle.main.bundleURL) -> Data? {
        for place in [folder, bundle] {
            if let file = p12(in: place) {
                if let known = last.withLock({ $0 }), known.data == file.data, known.password == file.password { return known.certificate }
                guard let certificate = try? open(file.data, password: file.password) else { return nil }
                last.withLock { $0 = (file.data, file.password, certificate) }
                return certificate
            }
            if let data = try? Data(contentsOf: place.appending(path: "signing_cert.pem")) { return CertificateFile(data).certificate }
        }
        return nil
    }

    private static func p12(in place: URL) -> (data: Data, password: String)? {
        guard let data = try? Data(contentsOf: place.appending(path: "signing.p12")) else { return nil }
        return (data, (try? String(contentsOf: place.appending(path: "signing_p12_password"), encoding: .utf8)) ?? "")
    }

    /// The one in Documents as a file to save somewhere else. One that came as .pem and .key is put together first.
    static func copy(in folder: URL = .documentsDirectory) -> (data: Data, password: String, certificate: Data)? {
        if let file = p12(in: folder) {
            return (try? open(file.data, password: file.password)).map { (file.data, file.password, $0) }
        }
        guard let certificate = (try? Data(contentsOf: folder.appending(path: "signing_cert.pem"))).flatMap({ CertificateFile($0).certificate }),
              let key = (try? Data(contentsOf: folder.appending(path: "signing_key.pem"))).flatMap({ CertificateFile($0).key }),
              let new = try? join(certificate, key) else { return nil }
        return (new.data, new.password, certificate)
    }

    /// Opens a .p12 and hands over its certificate (DER). Says exactly what is wrong when it does not work.
    static func open(_ data: Data, password: String) throws(Problem) -> Data {
        var items: CFArray?
        var options: [CFString: Any] = [kSecImportExportPassphrase: password]
        #if os(macOS)
        // Only for the tests: nothing goes into the keychain of the Mac.
        options[kSecImportToMemoryOnly] = true
        #endif
        switch SecPKCS12Import(data as CFData, options as CFDictionary, &items) {
        case errSecSuccess: break
        case errSecAuthFailed, errSecPkcs12VerifyFailure: throw .wrongPassword
        default: throw .unreadable
        }
        guard let identity = (items as? [[CFString: Any]])?.lazy.compactMap({ $0[kSecImportItemIdentity] }).first else { throw .noKey }
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity as! SecIdentity, &certificate) == errSecSuccess, let certificate else { throw .unreadable }
        return SecCertificateCopyData(certificate) as Data
    }

    /// A certificate and its key as one .p12 with a new password. Opens it once, so a broken one is never saved.
    static func join(_ certificate: Data, _ key: Data) throws -> (data: Data, password: String) {
        let password = PKCS12.newPassword()
        let data = try PKCS12.make(certificate: certificate, key: key, name: name(of: certificate) ?? "Freeside", password: password)
        guard try open(data, password: password) == certificate else { throw Problem.unreadable }
        return (data, password)
    }

    // MARK: What is in a certificate

    private static func read(_ certificate: Data) -> SecCertificate? { SecCertificateCreateWithData(nil, certificate as CFData) }

    static func name(of certificate: Data) -> String? { read(certificate).flatMap { SecCertificateCopySubjectSummary($0) as String? } }

    static func hasExpired(_ certificate: Data) -> Bool {
        guard let end = read(certificate).flatMap({ SecCertificateCopyNotValidAfterDate($0) as Date? }) else { return false }
        return end < .now
    }

    static func openKey(of certificate: Data) -> Data? {
        read(certificate).flatMap(SecCertificateCopyKey).flatMap { SecKeyCopyExternalRepresentation($0, nil) as Data? }
    }

    /// `key` is PKCS#1.
    static func belongs(_ key: Data, to certificate: Data) -> Bool {
        let about = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        guard let open = SecKeyCreateWithData(key as CFData, about, nil).flatMap(SecKeyCopyPublicKey),
              let data = SecKeyCopyExternalRepresentation(open, nil) as Data? else { return false }
        return data == openKey(of: certificate)
    }
}

/// What somebody picked. The name of a file says little, so only what is in it counts.
nonisolated struct CertificateFile {
    /// DER.
    private(set) var certificate: Data?
    /// PKCS#1.
    private(set) var key: Data?
    private(set) var p12: Data?

    init(_ data: Data) {
        if SecCertificateCreateWithData(nil, data as CFData) != nil {
            certificate = data
            return
        }
        // A .p12 starts with its version, which is 3.
        if let whole = DER.read(data), whole.tag == 0x30, whole.content.starts(with: [0x02, 0x01, 0x03]) {
            p12 = data
            return
        }
        for block in String(decoding: data, as: UTF8.self).matches(of: /-----BEGIN ([A-Z ]+)-----([A-Za-z0-9+\/=\s]+)-----END/) {
            guard let content = Data(base64Encoded: String(block.output.2), options: .ignoreUnknownCharacters) else { continue }
            switch block.output.1 {
            // The first one is the own one, the others are Apple's.
            case "CERTIFICATE" where certificate == nil && SecCertificateCreateWithData(nil, content as CFData) != nil: certificate = content
            case "RSA PRIVATE KEY": key = content
            case "PRIVATE KEY": key = Self.unwrapped(content)
            default: break
            }
        }
    }

    /// PKCS#8 is the same key with a note about its kind in front.
    private static func unwrapped(_ data: Data) -> Data? {
        guard let whole = DER.read(data), let version = DER.read(whole.content), let kind = DER.read(version.rest), let key = DER.read(kind.rest),
              kind.content.starts(with: DER.object(DER.rsa)), key.tag == 0x04 else { return nil }
        return key.content
    }
}
