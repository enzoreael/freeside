import CommonCrypto
import CryptoKit
import Foundation

/// What is left after signing in. It opens the developer pages of this Apple ID, so it belongs in the Keychain and nowhere else.
nonisolated struct AppleSession: Codable, Equatable, Sendable {
    let email: String
    /// First and last name as Apple has them. Can be empty.
    let name: String
    let dsid: String
    let token: String
}

/// Signs in at Apple, the way Xcode does: prove the password, type in the code, get a token for the developer pages.
actor GrandSlam {
    enum Step: Equatable, Sendable {
        /// A code shows on the other devices now.
        case codeOnDevices
        /// There are none, so it came as a text message.
        case codeAsText
        case done(AppleSession)
    }

    struct Addresses: Sendable {
        var service = URL(string: "https://gsa.apple.com/grandslam/GsService2")!
        var validate = URL(string: "https://gsa.apple.com/grandslam/GsService2/validate")!
        var auth = URL(string: "https://gsa.apple.com/auth")!
    }

    private let web: WebSession
    private let addresses: Addresses
    private let anisette: @Sendable () async throws -> Anisette
    /// Says how far it got, for the log. Never the email, the password, a code or a token.
    private let trace: @Sendable (String) -> Void

    /// Only in memory and only until it is over. Apple wants the proof again after the code.
    private var email = ""
    private var password = ""
    private var identity: (dsid: String, token: String)?
    /// The number a text message went to. Nil while the code is on the devices.
    private var phone: Int?

    private static let app = "com.apple.gs.xcode.auth"
    /// Since December 2026 Apple only signs in apps that say who they are. Freeside says that it is Freeside.
    static let whoAsks = [
        "X-Apple-I-Client-Bundle-Id": Bundle.main.bundleIdentifier ?? "com.freeside.app", "X-Apple-Client-App-Name": "Freeside"
    ]

    init(web: WebSession, addresses: Addresses = .init(), trace: @escaping @Sendable (String) -> Void = { _ in },
         anisette: @escaping @Sendable () async throws -> Anisette) {
        (self.web, self.addresses, self.trace, self.anisette) = (web, addresses, trace, anisette)
    }

    func signIn(_ email: String, _ password: String) async throws -> Step {
        // Capital letters in the address do not work.
        (self.email, self.password) = (email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), password)
        do {
            let step = try await prove()
            if case .done = step { forget() }
            return step
        } catch {
            forget()
            throw error
        }
    }

    /// Leaves nothing behind, also when somebody cancels.
    func forget() { (email, password, identity, phone) = ("", "", nil, nil) }

    // MARK: The code

    func finish(code: String) async throws -> AppleSession {
        if let phone { try await check(text: code, phone) } else { try await check(device: code) }
        guard case .done(let session) = try await prove(asksForCode: false) else { throw AppleIDError.wrongCode }
        forget()
        return session
    }

    func sendText() async throws {
        let (data, _) = try await second(addresses.auth, accept: "application/json")
        let known = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["trustedPhoneNumbers"] as? [[String: Any]]
        let number = Plist.number(known?.first?["id"]) ?? 1
        let answer = try await second(addresses.auth.appending(path: "verify/phone"), "PUT", ["phoneNumber": ["id": number], "mode": "sms"])
        trace("text message requested, answer \(answer.1.statusCode)")
        guard (200..<300).contains(answer.1.statusCode) || Self.isWaiting(answer.1.statusCode, answer.0) else { throw Self.refused(answer.1.statusCode, answer.0) }
        phone = number
    }

    private func sendToDevices() async throws {
        phone = nil
        let answer = try await second(addresses.auth.appending(path: "verify/trusteddevice"))
        trace("code on the devices requested, answer \(answer.1.statusCode)")
        guard (200..<300).contains(answer.1.statusCode) else { throw Self.refused(answer.1.statusCode, answer.0) }
    }

    /// 412: a message is on its way already and Apple waits for its code.
    private static func isWaiting(_ status: Int, _ data: Data) -> Bool {
        guard status == 412, let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any], answer["serviceErrors"] == nil,
              let code = answer["securityCode"] as? [String: Any] else { return false }
        return !["tooManyCodesSent", "tooManyCodesValidated", "securityCodeLocked", "securityCodeCooldown"].contains { code[$0] as? Bool == true }
    }

    private func check(device code: String) async throws {
        let answer = try await second(addresses.validate, more: ["security-code": code])
        let status = try Plist.read(answer.0, from: "apple code")
        switch Plist.number(status["ec"]) ?? 0 {
        case 0: return
        case -21669: throw AppleIDError.wrongCode
        case let number: throw Self.problem(number, status["em"] as? String)
        }
    }

    private func check(text code: String, _ phone: Int) async throws {
        let body: [String: Any] = ["securityCode": ["code": code], "phoneNumber": ["id": phone], "mode": "sms"]
        let answer = try await second(addresses.auth.appending(path: "verify/phone/securitycode"), "POST", body)
        guard answer.1.statusCode == 200 else {
            // 423 and 429: too often. Everything else in the 400s means that the code is wrong.
            throw [423, 429].contains(answer.1.statusCode) ? AppleIDError.tooManyTries
                : (400..<500).contains(answer.1.statusCode) ? .wrongCode : .badAnswer("apple code")
        }
    }

    private static func refused(_ status: Int, _ data: Data) -> AppleIDError {
        [423, 429].contains(status) ? .tooManyTries : status == 412 ? .locked : .badAnswer("apple code request \(status)")
    }

    /// Requests about the code carry who it is for.
    private func second(_ url: URL, _ method: String = "GET", _ body: [String: Any]? = nil, accept: String? = nil,
                        more: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        guard let identity else { throw AppleIDError.signedOut }
        var request = URLRequest(url: url)
        request.httpMethod = method
        let device = try await anisette()
        var headers = device.headers
        headers["User-Agent"] = device.agent
        headers["X-Apple-Identity-Token"] = Data("\(identity.dsid):\(identity.token)".utf8).base64EncodedString()
        headers["X-Apple-App-Info"] = Self.app
        headers["X-Xcode-Version"] = "27.0 (27A5218g)"
        headers["Accept-Language"] = "en-us"
        headers.merge(Self.whoAsks) { $1 }
        headers["Accept"] = accept ?? (body == nil ? "text/x-xml-plist" : "application/json")
        headers["Content-Type"] = body == nil ? "text/x-xml-plist" : "application/json"
        for (name, value) in headers.merging(more, uniquingKeysWith: { $1 }) { request.setValue(value, forHTTPHeaderField: name) }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return try await web.data(request)
    }

    // MARK: The password

    private func prove(asksForCode: Bool = true) async throws -> Step {
        // Once in 128 times a number begins with a zero and it starts over with new ones, before anything was proven.
        for _ in 0..<6 {
            let device = try await anisette()
            let srp = SecureRemotePassword()
            let start = try await send(["A2k": srp.publicKey, "ps": ["s2k", "s2k_fo"], "o": "init", "u": email], device)
            guard let salt = start["s"] as? Data, let rounds = Plist.number(start["i"]), let key = start["B"] as? Data, let c = start["c"] as? String,
                  // Far above what Apple uses, so a wrong answer cannot keep the phone busy.
                  (1...2_000_000).contains(rounds)
            else { throw AppleIDError.badAnswer("apple sign-in") }
            guard let stretched = SecureRemotePassword.stretch(password, salt: salt, rounds: rounds, asText: start["sp"] as? String == "s2k_fo") else {
                throw AppleIDError.badAnswer("apple sign-in")
            }
            guard let proof = srp.prove(user: email, password: stretched, salt: salt, serverKey: key) else { continue }
            let end = try await send(["M1": proof.mine, "c": c, "o": "complete", "u": email], device)
            guard let theirs = end["M2"] as? Data, let locked = end["spd"] as? Data else { throw AppleIDError.badAnswer("apple sign-in") }
            // Whoever is on the other side has to know the password too.
            guard theirs == proof.theirs else { throw AppleIDError.badAnswer("apple proof") }
            return try await next(try Self.open(locked, proof.key), end["Status"] as? [String: Any], device, asksForCode)
        }
        throw AppleIDError.badAnswer("apple sign-in")
    }

    private func next(_ account: [String: Any], _ status: [String: Any]?, _ device: Anisette, _ asksForCode: Bool) async throws -> Step {
        guard let dsid = account["adsid"] as? String, let token = account["GsIdmsToken"] as? String else { throw AppleIDError.badAnswer("apple account") }
        identity = (dsid, token)
        let wish = status?["au"] as? String
        trace("password accepted, next: \(wish ?? (Plist.number(status?["hsc"]) == 409 ? "code was sent" : "nothing"))")
        switch wish {
        case "trustedDeviceSecondaryAuth":
            guard asksForCode else { throw AppleIDError.wrongCode }
            try await sendToDevices()
            return .codeOnDevices
        case "secondaryAuth":
            guard asksForCode else { throw AppleIDError.wrongCode }
            try await sendText()
            return .codeAsText
        case nil:
            // The code is on the devices already. Asking again would send a second one.
            if Plist.number(status?["hsc"]) == 409 {
                guard asksForCode else { throw AppleIDError.wrongCode }
                phone = nil
                return .codeOnDevices
            }
        case .some:
            // "repair" only means that this account has no second factor. With anything else the next request tells.
            break
        }
        do {
            return try await openDeveloperPages(account, dsid, token, device)
        } catch AppleIDError.apple where wish != nil && wish != "repair" {
            // Apple wants something done on its own website first, such as a new phone number.
            throw AppleIDError.locked
        }
    }

    /// For the developer pages.
    private func openDeveloperPages(_ account: [String: Any], _ dsid: String, _ token: String, _ device: Anisette) async throws -> Step {
        guard let session = account["sk"] as? Data, let c = account["c"] as? Data else { throw AppleIDError.badAnswer("apple account") }
        var hmac = HMAC<SHA256>(key: SymmetricKey(data: session))
        for part in ["apptokens", dsid, Self.app] { hmac.update(data: Data(part.utf8)) }
        let answer = try await send([
            "app": [Self.app], "c": c, "checksum": Data(hmac.finalize()), "o": "apptokens", "t": token, "u": dsid
        ], device)
        guard let box = answer["et"] as? Data else { throw AppleIDError.badAnswer("apple token") }
        let tokens = try Plist.read(Self.unseal(box, session), from: "apple token")["t"] as? [String: Any]
        guard let mine = (tokens?[Self.app] as? [String: Any])?["token"] as? String else { throw AppleIDError.badAnswer("apple token") }
        let name = [account["fn"], account["ln"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: " ")
        return .done(AppleSession(email: email, name: name, dsid: dsid, token: mine))
    }

    private func send(_ request: [String: Any], _ device: Anisette) async throws -> [String: Any] {
        var request = request
        var about: [String: Any] = device.fields
        for (name, value) in ["bootstrap": true, "icscrec": true, "pbe": false, "prkgen": true] { about[name] = value }
        about["svct"] = "iCloud"
        about["loc"] = "en_US"
        about["capp"] = "Xcode"
        request["cpd"] = about
        var post = URLRequest(url: addresses.service)
        post.httpMethod = "POST"
        post.httpBody = try PropertyListSerialization.data(fromPropertyList: ["Header": ["Version": "1.0.1"], "Request": request], format: .xml, options: 0)
        let headers = ["Content-Type": "text/x-xml-plist", "Accept": "*/*", "User-Agent": device.agent, "X-Mme-Client-Info": device.currentClient,
                       "X-Apple-I-SRL-NO": device.fields["X-Apple-I-SRL-NO"] ?? "0"].merging(Self.whoAsks) { $1 }
        for (name, value) in headers { post.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await web.data(post)
        if response.statusCode == 503 { throw AppleIDError.busy }
        if response.statusCode == 429 { throw AppleIDError.tooManyTries }
        guard let answer = try Plist.read(data, from: "apple sign-in")["Response"] as? [String: Any] else {
            throw AppleIDError.badAnswer("apple sign-in")
        }
        let status = answer["Status"] as? [String: Any]
        let number = Plist.number(status?["ec"]) ?? 0
        trace("\(request["o"] as? String ?? "request"): answer \(response.statusCode), code \(number), state \(Plist.number(status?["hsc"]) ?? 0)")
        // Apple wants this device to be set up again.
        if Plist.number(status?["hsc"]) == 434 { throw AppleIDError.anisetteRejected }
        guard number == 0 else { throw Self.problem(number, status?["em"] as? String) }
        return answer
    }

    private static func problem(_ number: Int, _ text: String?) -> AppleIDError {
        switch number {
        case -20101, -22406: .wrongPassword
        // What Apple says since the end of 2026 when there is no such account.
        case -1 where text?.contains("IDMS") == true: .wrongPassword
        // Sounds like a wrong password, but Apple says it before it looks at one: the request did not name its app.
        case -20970: .busy
        case -21669: .wrongCode
        case -20209: .locked
        case -22421, -22409, -22410, -29004, -80045: .anisetteRejected
        default: .apple(number, text ?? "")
        }
    }

    // MARK: Opening what comes back

    /// AES-CBC with keys that come from the password proof.
    private static func open(_ locked: Data, _ key: Data) throws -> [String: Any] {
        func derive(_ text: String) -> Data { Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key))) }
        let (lock, start) = (derive("extra data key:"), derive("extra data iv:").prefix(16))
        var opened = [UInt8](repeating: 0, count: locked.count + kCCBlockSizeAES128)
        var length = 0
        let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                             [UInt8](lock), lock.count, [UInt8](start), [UInt8](locked), locked.count, &opened, opened.count, &length)
        guard status == kCCSuccess else { throw AppleIDError.badAnswer("apple account") }
        return try Plist.read(Data(opened.prefix(length)), from: "apple account")
    }

    /// AES-GCM: three bytes of version, sixteen for the start, the content, sixteen for the seal.
    private static func unseal(_ box: Data, _ key: Data) throws -> Data {
        let box = Data(box)
        guard box.count > 35, let nonce = try? AES.GCM.Nonce(data: box[3..<19]),
              let sealed = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: box[19..<(box.count - 16)], tag: box.suffix(16)),
              let opened = try? AES.GCM.open(sealed, using: SymmetricKey(data: key), authenticating: box.prefix(3))
        else { throw AppleIDError.badAnswer("apple token") }
        return opened
    }
}
