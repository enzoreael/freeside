import Foundation
import Security

/// A new key, and the paper that asks Apple for a certificate for it (PKCS#10). The key never leaves the phone.
nonisolated struct CertificateRequest: Sendable {
    let pem: String
    /// PKCS#1.
    let key: Data
    /// Finds the certificate that belongs to it in Apple's list.
    let openKey: Data

    init() throws {
        var error: Unmanaged<CFError>?
        let about = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as [CFString: Any]
        guard let key = SecKeyCreateRandomKey(about as CFDictionary, &error), let open = SecKeyCopyPublicKey(key),
              let openData = SecKeyCopyExternalRepresentation(open, nil) as Data?, let keyData = SecKeyCopyExternalRepresentation(key, nil) as Data?
        else { throw AppleIDError.badAnswer("key") }

        let rsa = DER.sequence(DER.object(DER.rsa), DER.null)
        let sha256 = DER.sequence(DER.object([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]), DER.null)
        let name = DER.sequence(DER.tag(0x31, DER.sequence(DER.object([0x55, 0x04, 0x03]), DER.tag(0x0C, Data("Freeside".utf8)))))
        // Version, name, key, and no wishes.
        let info = DER.sequence(DER.tag(0x02, Data([0])), name, DER.sequence(rsa, DER.bits(openData)), DER.tag(0xA0, Data()))
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, info as CFData, &error) as Data? else {
            throw AppleIDError.badAnswer("key")
        }
        pem = Self.pem(DER.sequence(info, sha256, DER.bits(signature)), "CERTIFICATE REQUEST")
        (self.key, openKey) = (keyData, openData)
    }

    #if DEBUG
    /// A certificate nobody trusts, good for one day. Only to look at the screens without Apple.
    func signedByItself(name: String) throws -> Data {
        let about = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        let sha256 = DER.sequence(DER.object([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]), DER.null)
        let who = DER.sequence(DER.set(DER.sequence(DER.object([0x55, 0x04, 0x03]), DER.tag(0x0C, Data(name.utf8)))))
        func time(_ date: Date) -> Data {
            let format = DateFormatter()
            (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "UTC"), "yyMMddHHmmss'Z'")
            return DER.tag(0x17, Data(format.string(from: date).utf8))
        }
        let info = DER.sequence(
            DER.number(Int.random(in: 1...Int(Int32.max))), sha256, who, DER.sequence(time(.now.addingTimeInterval(-60)), time(.now.addingTimeInterval(86_400))), who,
            DER.sequence(DER.sequence(DER.object(DER.rsa), DER.null), DER.bits(openKey))
        )
        guard let key = SecKeyCreateWithData(key as CFData, about, nil),
              let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, info as CFData, nil) as Data? else { throw AppleIDError.badAnswer("key") }
        return DER.sequence(info, sha256, DER.bits(signature))
    }
    #endif

    static func pem(_ data: Data, _ kind: String) -> String {
        "-----BEGIN \(kind)-----\n\(data.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]))\n-----END \(kind)-----\n"
    }
}

nonisolated enum DER {
    static func tag(_ tag: UInt8, _ content: Data) -> Data {
        var length = Data()
        if content.count < 128 { length.append(UInt8(content.count)) } else {
            let bytes = withUnsafeBytes(of: UInt32(content.count).bigEndian) { Data($0) }.drop { $0 == 0 }
            length = Data([0x80 | UInt8(bytes.count)]) + bytes
        }
        return Data([tag]) + length + content
    }

    static func sequence(_ parts: Data...) -> Data { tag(0x30, parts.reduce(Data(), +)) }
    static func set(_ parts: Data...) -> Data { tag(0x31, parts.reduce(Data(), +)) }
    static func octets(_ content: Data) -> Data { tag(0x04, content) }
    static func number(_ value: Int) -> Data {
        var bytes = withUnsafeBytes(of: UInt64(value).bigEndian) { Array($0) }
        // Without empty bytes in front, except where the number would look negative.
        while bytes.count > 1, bytes[0] == 0, bytes[1] < 0x80 { bytes.removeFirst() }
        return tag(0x02, Data(bytes))
    }
    static func object(_ bytes: [UInt8]) -> Data { tag(0x06, Data(bytes)) }
    static func bits(_ content: Data) -> Data { tag(0x03, Data([0]) + content) }
    static let null = Data([0x05, 0x00])
    static let rsa: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]

    /// The first thing in there, and what comes after it.
    static func read(_ data: Data) -> (tag: UInt8, content: Data, rest: Data)? {
        let bytes = Array(data)
        guard bytes.count >= 2 else { return nil }
        var (length, start) = (Int(bytes[1]), 2)
        if length >= 0x80 {
            let count = length & 0x7F
            guard (1...4).contains(count), bytes.count >= 2 + count else { return nil }
            length = bytes[2..<(2 + count)].reduce(0) { $0 << 8 | Int($1) }
            start += count
        }
        guard bytes.count - start >= length else { return nil }
        return (bytes[0], Data(bytes[start..<(start + length)]), Data(bytes[(start + length)...]))
    }
}
