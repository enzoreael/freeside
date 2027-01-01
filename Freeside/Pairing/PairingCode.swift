import CryptoKit
import Foundation

/// SRP-6a from the other side than signing in: here Freeside knows the code and the iPhone has to prove that somebody typed it in.
/// 3072 bits and SHA-512, as in Apple's pair-setup.
nonisolated struct PairingCode {
    static let prime = BigNumber(hex: """
        FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DDEF9519B3CD3A431B\
        302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7EDEE386BFB5A899FA5AE9F24117C4B1FE6\
        49286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F83655D23DCA3AD961C62F356208552BB9ED529077096966D\
        670C354E4ABC9804F1746C08CA18217C32905E462E36CE3BE39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF695581718\
        3995497CEA956AE515D2261898FA051015728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7D\
        B3970F85A6E1E4C7ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864D87602733EC86A64521F2B18177B200C\
        BBE117577A615D6C770988C0BAD946E208E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF
        """)
    static let generator = BigNumber(5)
    static let user = Data("Pair-Setup".utf8)
    private static let length = 384

    let code: String
    let salt: Data
    let publicKey: Data
    private let secret: BigNumber
    private let verifier: BigNumber

    init() { self.init(code: String(format: "%06d", Int.random(in: 0..<1_000_000)), salt: .random(16)) }

    init(code: String, salt: Data) {
        let (n, g) = (Self.prime, Self.generator)
        let x = BigNumber(Self.hash(salt, Self.hash(Self.user, Data(":\(code)".utf8))))
        let verifier = g.power(x, modulo: n)
        let k = BigNumber(Self.hash(n.data, g.data(length: Self.length)))
        // Without a zero in front both sides write the number the same way.
        while true {
            let secret = BigNumber(.random(32))
            let key = (k * verifier + g.power(secret, modulo: n)) % n
            guard key.data.count == Self.length else { continue }
            (self.code, self.salt, self.verifier, self.secret, publicKey) = (code, salt, verifier, secret, key.data)
            return
        }
    }

    /// The key for the rest and the answer to the iPhone. Nil when the code was wrong.
    func check(theirKey: Data, proof: Data) -> (key: Data, answer: Data)? {
        let (n, g) = (Self.prime, Self.generator)
        let a = BigNumber(theirKey)
        guard !(a % n).isZero else { return nil }
        let u = BigNumber(Self.hash(a.data, publicKey))
        let shared = (a * verifier.power(u, modulo: n) % n).power(secret, modulo: n)
        let key = Self.hash(shared.data)
        let mix = Data(zip(Self.hash(n.data), Self.hash(g.data)).map { $0 ^ $1 })
        let wanted = Self.hash(mix, Self.hash(Self.user), salt, a.data(length: Self.length), publicKey, key)
        guard wanted == proof else { return nil }
        return (key, Self.hash(a.data, wanted, key))
    }

    static func hash(_ parts: Data...) -> Data {
        var hasher = SHA512()
        for part in parts { hasher.update(data: part) }
        return Data(hasher.finalize())
    }
}

nonisolated extension Data {
    static func random(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: 0...255) }) }
}
