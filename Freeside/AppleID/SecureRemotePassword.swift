import CommonCrypto
import CryptoKit
import Foundation

/// SRP-6a the way Apple does it: 2048 bits, SHA-256, and the user name is left out of `x`.
///
/// The password itself never leaves the phone, not even encrypted. Both sides only prove that they know it.
nonisolated struct SecureRemotePassword {
    static let prime = BigNumber(hex: """
        AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050A37329CBB4A099ED8193E0757767A13DD52312AB4B03310D\
        CD7F48A9DA04FD50E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B855F97993EC975EEAA80D740ADBF4FF74\
        7359D041D5C33EA71D281E446B14773BCA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748544523B524B0D57D\
        5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6\
        94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73
        """)
    static let generator = BigNumber(2)
    private static let length = 256

    private let secret: BigNumber
    /// "A2k" in the first request.
    let publicKey: Data

    init() {
        // Without a zero in front there is only one way to write it, so both sides hash the same bytes.
        while true {
            let secret = BigNumber(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
            let key = Self.generator.power(secret, modulo: Self.prime).data
            if key.count == Self.length {
                (self.secret, publicKey) = (secret, key)
                return
            }
        }
    }

    /// For tests with known numbers.
    init(secret: Data) {
        self.secret = BigNumber(secret)
        publicKey = Self.generator.power(self.secret, modulo: Self.prime).data(length: Self.length)
    }

    struct Proof {
        /// "M1", sent to Apple.
        let mine: Data
        /// "M2" has to be this, or it is not Apple.
        let theirs: Data
        let key: Data
    }

    /// Nil when it has to start over with new numbers: a number began with a zero, or the server sent nonsense.
    func prove(user: String, password: Data, salt: Data, serverKey: Data) -> Proof? {
        let (n, g) = (Self.prime, Self.generator)
        let b = BigNumber(serverKey)
        guard !(b % n).isZero, b.data.count == Self.length else { return nil }
        let k = BigNumber(Self.hash(n.data, g.data(length: Self.length)))
        let u = BigNumber(Self.hash(publicKey, b.data))
        guard !u.isZero else { return nil }
        let x = BigNumber(Self.hash(salt, Self.hash(Data(":".utf8), password)))
        // (B - k * g^x) ^ (a + u * x). One prime on top keeps it above zero.
        let base = (b + n - k * g.power(x, modulo: n) % n) % n
        let shared = base.power(secret + u * x, modulo: n).data
        guard shared.count == Self.length else { return nil }
        let key = Self.hash(shared)
        let mix = Data(zip(Self.hash(n.data), Self.hash(g.data(length: Self.length))).map { $0 ^ $1 })
        let mine = Self.hash(mix, Self.hash(Data(user.utf8)), salt, publicKey, b.data, key)
        return Proof(mine: mine, theirs: Self.hash(publicKey, mine, key), key: key)
    }

    /// The password is stretched before it goes into the proof. `s2k_fo` writes the hash as text first.
    static func stretch(_ password: String, salt: Data, rounds: Int, asText: Bool) -> Data? {
        var hashed = hash(Data(password.utf8))
        if asText { hashed = Data(hashed.map { String(format: "%02x", $0) }.joined().utf8) }
        var result = Data(count: 32)
        let status = result.withUnsafeMutableBytes { result in
            salt.withUnsafeBytes { salt in
                hashed.withUnsafeBytes { hashed in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        hashed.bindMemory(to: CChar.self).baseAddress, hashed.count,
                        salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds),
                        result.bindMemory(to: UInt8.self).baseAddress, 32
                    )
                }
            }
        }
        return status == kCCSuccess ? result : nil
    }

    static func hash(_ parts: Data...) -> Data {
        var hasher = SHA256()
        for part in parts { hasher.update(data: part) }
        return Data(hasher.finalize())
    }
}
