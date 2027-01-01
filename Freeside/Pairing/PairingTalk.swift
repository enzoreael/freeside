import CryptoKit
import Foundation

/// The conversation with the iPhone while it pairs with Freeside. Since iOS 27 the iPhone can start it itself, from Settings.
/// Only turns what comes in into what goes out, so it can be tested without a network.
///
/// How it goes was found out by Jackson Coxson for `idevice` (https://github.com/jkcoxson/idevice, MIT License). This is written
/// anew in Swift after it.
nonisolated struct PairingTalk {
    enum Event: Equatable { case code(String), wrongCode, paired(PairedPhone) }

    struct Failure: Error { let place: String }

    /// Stands in Settings: "Pair with Freeside".
    static let name = "Freeside"
    /// iOS only pairs with computers, so it has to be one.
    private static let model = "Mac17,7"

    let key = Curve25519.Signing.PrivateKey()
    let identifier = UUID().uuidString.lowercased()
    private let recognitionKey = Data.random(16)
    private var count = 0
    private var code: PairingCode?
    private var shared: Data?

    /// How it announces itself in the network.
    var announcement: [String: String] {
        ["name": Self.name, "identifier": identifier, "authTag": SipHash.tag(key: recognitionKey, text: identifier).base64EncodedString(),
         "model": Self.model, "flags": "1", "ver": "26", "minVer": "17"]
    }

    /// Another try begins from the start. The key and the identifier stay.
    mutating func restart() { (count, code, shared) = (0, nil, nil) }

    // MARK: Messages

    private static let start = Data("RPPairing".utf8)

    /// Cuts the first whole message off. Nil while it is not complete.
    static func cut(_ buffer: inout Data) throws -> [String: Any]? {
        let head = start.count + 2
        guard buffer.count >= head else { return nil }
        buffer = Data(buffer)
        guard buffer.prefix(start.count) == start else { throw Failure(place: "start") }
        let end = head + Int(buffer[start.count]) << 8 + Int(buffer[start.count + 1])
        guard buffer.count >= end else { return nil }
        defer { buffer = Data(buffer.dropFirst(end)) }
        guard let message = try? JSONSerialization.jsonObject(with: buffer[head..<end]) as? [String: Any] else { throw Failure(place: "message") }
        return message
    }

    private mutating func pack(_ content: [String: Any]) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: [
            "message": ["plain": ["_0": content]], "originatedBy": "device", "sequenceNumber": count
        ] as [String: Any])
        count += 1
        guard json.count <= 0xFFFF else { throw Failure(place: "size") }
        return Self.start + Data([UInt8(json.count >> 8), UInt8(json.count & 0xFF)]) + json
    }

    private mutating func pack(_ pieces: PairingPieces) throws -> Data {
        try pack(["event": ["_0": ["pairingData": ["_0": [
            "data": pieces.data.base64EncodedString(), "startNewSession": false, "kind": "setupManualPairing"
        ] as [String: Any]]]]])
    }

    /// Follows a path through the dictionaries.
    private static func find(_ path: String..., in message: [String: Any]) -> Any? {
        path.reduce(message as Any?) { ($0 as? [String: Any])?[$1] }
    }

    // MARK: Answering

    mutating func answer(_ message: [String: Any]) throws -> (Data?, Event?) {
        guard let content = Self.find("message", "plain", "_0", in: message) as? [String: Any] else { throw Failure(place: "content") }
        if let hello = Self.find("request", "_0", "handshake", "_0", in: content) as? [String: Any] {
            // It only does that with a computer it knows, and Freeside is a new one every time.
            if Self.find("hostOptions", "attemptPairVerify", in: hello) as? Bool == true { throw Failure(place: "verify") }
            return (try greet(), nil)
        }
        guard let text = Self.find("event", "_0", "pairingData", "_0", "data", in: content) as? String, let data = Data(base64Encoded: text),
              let pieces = PairingPieces.read(data) else { throw Failure(place: "pairing data") }
        if let error = pieces[.error] { throw Failure(place: "refused \(error.first ?? 0)") }
        switch pieces[.state]?.first {
        case 1: return try showCode()
        case 3: return try checkCode(pieces)
        case 5: return try exchange(pieces)
        case let step: throw Failure(place: "step \(step ?? 0)")
        }
    }

    private mutating func greet() throws -> Data {
        try pack(["response": ["forRequestIdentifier": 0, "_1": ["handshake": ["_0": [
            "wireProtocolVersion": 26, "minimumSupportedWireProtocolVersion": 8,
            "deviceOptions": ["allowsPairSetup": true, "allowsPinlessPairing": false, "allowsIncomingTunnelConnections": false,
                              "allowsUpgradeOfLockdownPairings": false, "allowsSharingSensitiveInfo": false],
            "peerDeviceInfo": ["udid": "", "identifier": "", "name": Self.name, "model": Self.model, "deviceKVSIncludesSensitiveInfo": false] as [String: Any]
        ] as [String: Any]]]] as [String: Any]])
    }

    private mutating func showCode() throws -> (Data?, Event?) {
        let new = PairingCode()
        (code, shared) = (new, nil)
        var pieces = PairingPieces()
        pieces.add(.state, Data([2]))
        pieces.add(.salt, new.salt)
        pieces.add(.publicKey, new.publicKey)
        return (try pack(pieces), .code(new.code))
    }

    private mutating func checkCode(_ theirs: [PairingPieces.Kind: Data]) throws -> (Data?, Event?) {
        // Every code is good for one try, so nobody can guess their way through.
        guard let code, let key = theirs[.publicKey], let proof = theirs[.proof] else { throw Failure(place: "proof") }
        self.code = nil
        var pieces = PairingPieces()
        pieces.add(.state, Data([4]))
        guard let good = code.check(theirKey: key, proof: proof) else {
            pieces.add(.error, Data([2]))
            return (try pack(pieces), .wrongCode)
        }
        shared = good.key
        pieces.add(.proof, good.answer)
        return (try pack(pieces), nil)
    }

    /// Both sides tell who they are, encrypted with what only the right code gives.
    private mutating func exchange(_ theirs: [PairingPieces.Kind: Data]) throws -> (Data?, Event?) {
        guard let shared, let locked = theirs[.encrypted], locked.count > 16 else { throw Failure(place: "exchange") }
        func derive(_ name: String) -> SymmetricKey {
            HKDF<SHA512>.deriveKey(inputKeyMaterial: SymmetricKey(data: shared), salt: Data("Pair-Setup-\(name)-Salt".utf8),
                                   info: Data("Pair-Setup-\(name)-Info".utf8), outputByteCount: 32)
        }
        func nonce(_ name: String) throws -> ChaChaPoly.Nonce { try .init(data: Data(count: 4) + Data(name.utf8)) }
        let lock = derive("Encrypt")
        let box = try ChaChaPoly.SealedBox(nonce: nonce("PS-Msg05"), ciphertext: locked.dropLast(16), tag: locked.suffix(16))
        guard let open = try? ChaChaPoly.open(box, using: lock), let about = PairingPieces.read(open)?[.info].flatMap(Opack.read),
              let udid = about["remotepairing_udid"] as? String, let recognition = about["altIRK"] as? Data, recognition.count == 16
        else { throw Failure(place: "identity") }

        let mine = key.publicKey.rawRepresentation
        let sign = derive("Accessory-Sign").withUnsafeBytes { Data($0) } + Data(identifier.utf8) + mine
        var inside = PairingPieces()
        inside.add(.identifier, Data(identifier.utf8))
        inside.add(.publicKey, mine)
        inside.add(.signature, try key.signature(for: sign))
        // The addresses are made up, iOS only wants them to be there.
        inside.add(.info, Opack.write([
            "altIRK": recognitionKey, "btAddr": "11:22:33:44:55:66", "mac": Data([0x11, 0x22, 0x33, 0x44, 0x55, 0x66]),
            "remotepairing_serial_number": "AAAAAAAAAAAA", "accountID": identifier, "remotepairing_udid": "", "model": Self.model, "name": Self.name
        ]))
        let sealed = try ChaChaPoly.seal(inside.data, using: lock, nonce: nonce("PS-Msg06"))
        var pieces = PairingPieces()
        pieces.add(.encrypted, sealed.ciphertext + sealed.tag)
        pieces.add(.state, Data([6]))
        let phone = PairedPhone(udid: udid, name: about["name"] as? String ?? "", recognitionKey: recognition)
        return (try pack(pieces), .paired(phone))
    }
}
