import Foundation
import Security

/// A new key, and the paper that asks Apple for a certificate for it (PKCS#10). The key never leaves the phone.
nonisolated struct CertificateRequest: Sendable {
    let pem: String
    /// PKCS#1, as `signing_key.pem` has it.
    let keyPem: String

    init() throws {
        var error: Unmanaged<CFError>?
        let about = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as [CFString: Any]
        guard let key = SecKeyCreateRandomKey(about as CFDictionary, &error), let open = SecKeyCopyPublicKey(key),
              let openData = SecKeyCopyExternalRepresentation(open, nil) as Data?, let keyData = SecKeyCopyExternalRepresentation(key, nil) as Data?
        else { throw AppleIDError.badAnswer("key") }

        let rsa = DER.sequence(DER.object([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]), DER.null)
        let sha256 = DER.sequence(DER.object([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]), DER.null)
        let name = DER.sequence(DER.tag(0x31, DER.sequence(DER.object([0x55, 0x04, 0x03]), DER.tag(0x0C, Data("Freeside".utf8)))))
        // Version, name, key, and no wishes.
        let info = DER.sequence(DER.tag(0x02, Data([0])), name, DER.sequence(rsa, DER.bits(openData)), DER.tag(0xA0, Data()))
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, info as CFData, &error) as Data? else {
            throw AppleIDError.badAnswer("key")
        }
        pem = Self.pem(DER.sequence(info, sha256, DER.bits(signature)), "CERTIFICATE REQUEST")
        keyPem = Self.pem(keyData, "RSA PRIVATE KEY")
    }

    static func pem(_ data: Data, _ kind: String) -> String {
        "-----BEGIN \(kind)-----\n\(data.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]))\n-----END \(kind)-----\n"
    }

    /// The content between the lines, for a file that has one certificate.
    static func content(ofPem text: String) -> Data? {
        let lines = text.split(whereSeparator: \.isNewline)
        guard let start = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN CERTIFICATE") }),
              let end = lines[start...].firstIndex(where: { $0.hasPrefix("-----END CERTIFICATE") }) else { return nil }
        return Data(base64Encoded: lines[(start + 1)..<end].joined())
    }
}

private nonisolated enum DER {
    static func tag(_ tag: UInt8, _ content: Data) -> Data {
        var length = Data()
        if content.count < 128 { length.append(UInt8(content.count)) } else {
            let bytes = withUnsafeBytes(of: UInt32(content.count).bigEndian) { Data($0) }.drop { $0 == 0 }
            length = Data([0x80 | UInt8(bytes.count)]) + bytes
        }
        return Data([tag]) + length + content
    }

    static func sequence(_ parts: Data...) -> Data { tag(0x30, parts.reduce(Data(), +)) }
    static func object(_ bytes: [UInt8]) -> Data { tag(0x06, Data(bytes)) }
    static func bits(_ content: Data) -> Data { tag(0x03, Data([0]) + content) }
    static let null = Data([0x05, 0x00])
}
