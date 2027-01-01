import Foundation
import Security

/// The certificate Freeside signs with, from the files in Documents that `SigningIdentityStatus` looks for too.
nonisolated enum SigningCertificate {
    /// DER. Nil when there is none, or when the password does not fit.
    static func current(in folder: URL = .documentsDirectory, bundle: URL = Bundle.main.bundleURL) -> Data? {
        for place in [folder, bundle] {
            if let data = try? Data(contentsOf: place.appending(path: "signing.p12")) {
                let password = (try? String(contentsOf: place.appending(path: "signing_p12_password"), encoding: .utf8)) ?? ""
                return certificate(inP12: data, password: password)
            }
            if let text = try? String(contentsOf: place.appending(path: "signing_cert.pem"), encoding: .utf8) {
                return CertificateRequest.content(ofPem: text)
            }
        }
        return nil
    }

    static func certificate(inP12 data: Data, password: String) -> Data? {
        var items: CFArray?
        var options: [CFString: Any] = [kSecImportExportPassphrase: password]
        #if os(macOS)
        // Only for the tests: nothing goes into the keychain of the Mac.
        options[kSecImportToMemoryOnly] = true
        #endif
        guard SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[CFString: Any]])?.first, let identity = first[kSecImportItemIdentity] else { return nil }
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity as! SecIdentity, &certificate) == errSecSuccess, let certificate else { return nil }
        return SecCertificateCopyData(certificate) as Data
    }

    /// A new one, for whoever has none. Both files are the ones the engine reads.
    static func save(_ certificate: Data, _ request: CertificateRequest, in folder: URL = .documentsDirectory) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The key first. A certificate without its key would look as if it was ready.
        let options: Data.WritingOptions = [.atomic]
        try Data(request.keyPem.utf8).write(to: folder.appending(path: "signing_key.pem"), options: options)
        try Data(CertificateRequest.pem(certificate, "CERTIFICATE").utf8).write(to: folder.appending(path: "signing_cert.pem"), options: options)
    }
}
