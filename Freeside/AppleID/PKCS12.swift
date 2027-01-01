import CommonCrypto
import CryptoKit
import Foundation

/// Writes a .p12: one certificate and its key behind a password. iOS can only read these files, not make them.
///
/// Triple DES and SHA-1, the same as Keychain Access writes, because every signing tool can read that. What protects the file is
/// the password, so take a long random one (`newPassword`).
nonisolated enum PKCS12 {
    private static let rounds = 2048

    /// `key` is PKCS#1.
    static func make(certificate: Data, key: Data, name: String, password: String) throws -> Data {
        let id = Data(Insecure.SHA1.hash(data: certificate))
        let about = DER.set(
            DER.sequence(DER.object(pkcs9 + [20]), DER.set(DER.tag(0x1E, name.data(using: .utf16BigEndian) ?? Data()))),
            DER.sequence(DER.object(pkcs9 + [21]), DER.set(DER.octets(id)))
        )
        let inner = DER.sequence(DER.number(0), DER.sequence(DER.object(DER.rsa), DER.null), DER.octets(key))
        let keyLock = try lock(inner, password)
        let keyBag = DER.sequence(DER.object(pkcs12 + [10, 1, 2]), DER.tag(0xA0, DER.sequence(keyLock.how, DER.octets(keyLock.data))), about)

        let x509 = DER.sequence(DER.object(pkcs9 + [22, 1]), DER.tag(0xA0, DER.octets(certificate)))
        let certificateBag = DER.sequence(DER.object(pkcs12 + [10, 1, 3]), DER.tag(0xA0, x509), about)
        let lock = try lock(DER.sequence(certificateBag), password)
        let hidden = DER.sequence(DER.number(0), DER.sequence(DER.object(plain), lock.how, DER.tag(0x80, lock.data)))

        let content = DER.sequence(DER.sequence(DER.object(encrypted), DER.tag(0xA0, hidden)), wrapped(DER.sequence(keyBag)))
        let salt = random(8)
        let seal = Data(HMAC<Insecure.SHA1>.authenticationCode(for: content, using: SymmetricKey(data: derive(3, 20, password, salt))))
        let sha1 = DER.sequence(DER.object([0x2B, 0x0E, 0x03, 0x02, 0x1A]), DER.null)
        return DER.sequence(DER.number(3), wrapped(content), DER.sequence(DER.sequence(sha1, DER.octets(seal)), DER.octets(salt), DER.number(rounds)))
    }

    /// Four groups of five, without letters and numbers that look alike.
    static func newPassword() -> String {
        let signs = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return (0..<4).map { _ in String((0..<5).map { _ in signs.randomElement()! }) }.joined(separator: "-")
    }

    // MARK: How it is locked

    private static let pkcs9: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09]
    private static let pkcs12: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C]
    private static let plain: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01]
    private static let encrypted: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x06]

    private static func wrapped(_ data: Data) -> Data { DER.sequence(DER.object(plain), DER.tag(0xA0, DER.octets(data))) }
    private static func random(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: 0...255) }) }

    private static func lock(_ data: Data, _ password: String) throws -> (how: Data, data: Data) {
        let salt = random(8)
        let (key, start) = (derive(1, kCCKeySize3DES, password, salt), derive(2, kCCBlockSize3DES, password, salt))
        var out = [UInt8](repeating: 0, count: data.count + kCCBlockSize3DES)
        var count = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithm3DES), CCOptions(kCCOptionPKCS7Padding),
                             Array(key), key.count, Array(start), Array(data), data.count, &out, out.count, &count)
        guard status == kCCSuccess else { throw AppleIDError.badAnswer("p12") }
        return (DER.sequence(DER.object(pkcs12 + [1, 3]), DER.sequence(DER.octets(salt), DER.number(rounds))), Data(out.prefix(count)))
    }

    /// RFC 7292, appendix B.2. `use` is 1 for the key, 2 for the first block and 3 for the seal.
    private static func derive(_ use: UInt8, _ count: Int, _ password: String, _ salt: Data) -> Data {
        let block = 64
        func filled(_ data: [UInt8]) -> [UInt8] {
            data.isEmpty ? [] : (0..<(data.count + block - 1) / block * block).map { data[$0 % data.count] }
        }
        var mix = filled(Array(salt)) + filled(Array(password.data(using: .utf16BigEndian) ?? Data()) + [0, 0])
        var out = Data()
        while out.count < count {
            var hash = Data(Insecure.SHA1.hash(data: [UInt8](repeating: use, count: block) + mix))
            for _ in 1..<rounds { hash = Data(Insecure.SHA1.hash(data: hash)) }
            out += hash
            let add = filled(Array(hash))
            for start in stride(from: 0, to: mix.count, by: block) {
                var carry = 1
                for index in (0..<block).reversed() {
                    carry += Int(mix[start + index]) + Int(add[index])
                    mix[start + index] = UInt8(carry & 0xFF)
                    carry >>= 8
                }
            }
        }
        return out.prefix(count)
    }
}
