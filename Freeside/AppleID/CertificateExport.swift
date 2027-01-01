import Foundation

/// A certificate ready to save or share, together with the password that opens the .p12.
nonisolated struct ExportedCertificate: Identifiable {
    let id = UUID()
    let url: URL
    let password: String
}

nonisolated enum CertificateExport {
    struct Failure: Error {
        let title: String
        let text: String
    }

    /// The certificate already stored as a .p12 is copied as it is (with the password it was imported with).
    /// A certificate created through the Apple ID is stored as PEM and is packaged into a new .p12.
    static func make(in folder: URL = .documentsDirectory, bundle: URL = Bundle.main.bundleURL) throws -> (data: Data, password: String) {
        let fm = FileManager.default
        for place in [folder, bundle] {
            let p12 = place.appending(path: "signing.p12")
            if fm.fileExists(atPath: p12.path), let data = try? Data(contentsOf: p12), !data.isEmpty {
                let password = (try? String(contentsOf: place.appending(path: "signing_p12_password"), encoding: .utf8)) ?? ""
                return (data, password)
            }
        }

        for place in [folder, bundle] {
            let certURL = place.appending(path: "signing_cert.pem")
            let keyURL = place.appending(path: "signing_key.pem")
            guard let cert = try? Data(contentsOf: certURL), let key = try? Data(contentsOf: keyURL) else { continue }
            let password = randomPassword()
            guard let data = FPCreateP12(cert, key, password) else { continue }
            return (data, password)
        }

        throw Failure(title: "Nothing to export yet",
                      text: "Add your certificate in Signing first, then come back and export it")
    }

    static func write(_ data: Data, in folder: URL = .documentsDirectory) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "Freeside.p12")
        guard SigningIdentityImport.writeSynced(data, to: url) else {
            throw Failure(title: "That couldn't be saved", text: "Your iPhone may be full. Free up some space and try again")
        }
        return url
    }

    static func randomPassword(length: Int = 16) -> String {
        let alphabet = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<length).map { _ in alphabet.randomElement()! })
    }
}
