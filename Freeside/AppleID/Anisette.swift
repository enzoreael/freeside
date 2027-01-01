import CryptoKit
import Foundation

/// The proof that a real Apple device signs in. It is only good for about a minute, so it is asked for again before every step.
nonisolated struct Anisette: Sendable {
    /// X-Apple-I-MD
    let oneTimePassword: String
    /// X-Apple-I-MD-M
    let machineID: String
    /// X-Apple-I-MD-RINFO
    let routing: String
    /// X-Apple-I-MD-LU
    let localUser: String
    /// X-Mme-Device-Id
    let deviceID: String
    /// X-Mme-Client-Info, as the source has it.
    let client: String
    /// The User-Agent that belongs to it. Apple wants both to fit together.
    let agent: String
    /// X-Apple-I-SRL-NO. Apple blocks old serials, so the sign-in identity rotates together with this value.
    var serial = AnisetteIdentity.currentSerial
    var date = Date.now

    /// A current Mac identity. Apple rejects old serials and stale anisette client info; both come from the same
    /// modern macOS identity, as Xcode and iLoader send it.
    static let clientInfo = "<MacBookPro17,1> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
    static let userAgent = "akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0"

    var currentClient: String { Self.clientInfo }
    var currentAgent: String { Self.userAgent }

    /// Everything Apple wants to know about the device, for the header of a request or inside of it.
    var fields: [String: String] {
        [
            "X-Apple-I-MD": oneTimePassword, "X-Apple-I-MD-M": machineID, "X-Apple-I-MD-RINFO": routing,
            "X-Apple-I-MD-LU": localUser, "X-Mme-Device-Id": deviceID, "X-Apple-I-SRL-NO": serial,
            "X-Apple-I-Client-Time": date.formatted(.iso8601), "X-Apple-I-TimeZone": "UTC", "X-Apple-Locale": "en_US"
        ]
    }

    var headers: [String: String] { fields.merging(["X-Mme-Client-Info": currentClient]) { $1 } }
}

/// Where the proof comes from. The iPhone itself goes first when the app has a source for it, then the servers.
nonisolated protocol AnisetteSource: Sendable {
    /// Its address, or "phone".
    var id: String { get }
    func fetch() async throws -> Anisette
}

/// What makes this copy of Freeside look like one and the same device every time. Another one means a new code from Apple.
///
/// It stands for a made-up Mac and says nothing about the iPhone or the person.
nonisolated struct AnisetteIdentity: Codable, Equatable, Sendable {
    let identifier: Data
    /// Comes from Apple once and belongs to the identifier. Every server can work with it, so changing the server costs nothing.
    var provisioning: Data?
    /// The serial Apple expects in X-Apple-I-SRL-NO. Apple started refusing the old `C02000000000`
    /// value on 1 January 2027 (error -20970), so the identity rotates to this one.
    static let currentSerial = "C02000010000"
    var serial: String? = AnisetteIdentity.currentSerial

    init() { identifier = Data((0..<16).map { _ in UInt8.random(in: 0...255) }) }

    var localUser: String { SHA256.hash(data: identifier).map { String(format: "%02X", $0) }.joined() }
    var deviceID: String {
        let hex = identifier.map { String(format: "%02X", $0) }.joined()
        let cuts = [0, 8, 12, 16, 20, 32]
        return zip(cuts, cuts.dropFirst()).map { hex.dropFirst($0).prefix($1 - $0) }.joined(separator: "-")
    }
}

/// Keeps the identity, and lets only one source set it up at a time.
nonisolated protocol AnisetteIdentityStore: Sendable {
    func load() -> AnisetteIdentity
    func save(_ identity: AnisetteIdentity)
}

/// A public server that speaks the third version of the protocol, as SideStore's do.
///
/// It gets the made-up device and sends back the proof. It never sees the email, the password, a code or the session.
/// Only https and wss.
actor AnisetteServer: AnisetteSource {
    nonisolated let id: String
    private let address: URL
    private let store: AnisetteIdentityStore
    private let web: WebSession
    private let apple: URL
    private var info: ClientInfo?

    private struct ClientInfo: Decodable { let client_info: String; let user_agent: String }

    init(address: URL, store: AnisetteIdentityStore, web: WebSession, apple: URL = URL(string: "https://gsa.apple.com/grandslam/GsService2/lookup")!) {
        (id, self.address, self.store, self.web, self.apple) = (address.absoluteString, address, store, web, apple)
    }

    func fetch() async throws -> Anisette {
        let info = try await clientInfo()
        var identity = store.load()
        if identity.provisioning == nil { identity = try await provision(identity, info) }
        do {
            return try await headers(identity, info)
        } catch AppleIDError.anisetteRejected {
            // The device is not known any more, so it is set up again. Once, not in circles.
            identity.provisioning = nil
            return try await headers(provision(identity, info), info)
        }
    }

    private func clientInfo() async throws -> ClientInfo {
        if let info { return info }
        let data = try await web.data(URLRequest(url: address.appending(path: "v3/client_info"), timeoutInterval: 4)).0
        guard let new = try? JSONDecoder().decode(ClientInfo.self, from: data) else { throw AppleIDError.badAnswer("anisette client info") }
        info = new
        return new
    }

    private func headers(_ identity: AnisetteIdentity, _ info: ClientInfo) async throws -> Anisette {
        var request = URLRequest(url: address.appending(path: "v3/get_headers"), timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode([
            "identifier": identity.identifier.base64EncodedString(),
            "adi_pb": (identity.provisioning ?? Data()).base64EncodedString()
        ])
        let data = try await web.data(request).0
        guard let answer = try? JSONDecoder().decode([String: String].self, from: data) else { throw AppleIDError.badAnswer("anisette headers") }
        if answer["result"] == "GetHeadersError" {
            // -45061: this device was never set up, or it is gone. Some servers cannot read what another kind of server set up and say it
            // in other words. Setting it up again helps with all of that, only not when the server is busy.
            let reason = answer["message"] ?? ""
            throw reason.lowercased().contains("busy") ? AppleIDError.badAnswer("anisette headers, \(reason.prefix(80))") : AppleIDError.anisetteRejected
        }
        guard let password = answer["X-Apple-I-MD"], let machine = answer["X-Apple-I-MD-M"], let routing = answer["X-Apple-I-MD-RINFO"] else {
            throw AppleIDError.badAnswer("anisette headers")
        }
        return Anisette(oneTimePassword: password, machineID: machine, routing: routing, localUser: identity.localUser,
                        deviceID: identity.deviceID, client: Anisette.clientInfo, agent: Anisette.userAgent,
                        serial: identity.serial ?? AnisetteIdentity.currentSerial)
    }

    // MARK: Setting it up, once

    /// The server says what it needs next and Freeside gets it from Apple, so the server never talks to Apple for us.
    private func provision(_ identity: AnisetteIdentity, _ info: ClientInfo) async throws -> AnisetteIdentity {
        let urls = try await fromApple(apple, nil, identity, info)["urls"] as? [String: Any]
        guard let start = (urls?["midStartProvisioning"] as? String).flatMap(URL.init(string:)),
              let finish = (urls?["midFinishProvisioning"] as? String).flatMap(URL.init(string:)),
              var parts = URLComponents(url: address.appending(path: "v3/provisioning_session"), resolvingAgainstBaseURL: false)
        else { throw AppleIDError.badAnswer("apple lookup") }
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"

        let socket = web.socket(parts.url!)
        socket.resume()
        // A server that goes quiet must not keep the sheet waiting forever.
        let watch = Task {
            try await Task.sleep(for: .seconds(12))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer {
            watch.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
        }
        func send(_ answer: [String: String]) async throws {
            do { try await socket.send(.string(String(decoding: JSONEncoder().encode(answer), as: UTF8.self))) } catch { throw AppleIDError.badAnswer("anisette setup") }
        }
        // Three questions and the result. A few more in case a server says something in between.
        for _ in 0..<12 {
            guard case .string(let text) = try await heard(socket),
                  let message = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { continue }
            switch message["result"] {
            case "GiveIdentifier":
                try await send(["identifier": identity.identifier.base64EncodedString()])
            case "GiveStartProvisioningData":
                let answer = try await fromApple(start, [:], identity, info)
                guard let spim = answer["spim"] as? String else { throw AppleIDError.badAnswer("apple provisioning") }
                try await send(["spim": spim])
            case "GiveEndProvisioningData":
                guard let cpim = message["cpim"] else { throw AppleIDError.badAnswer("anisette provisioning") }
                let answer = try await fromApple(finish, ["cpim": cpim], identity, info)
                guard let ptm = answer["ptm"] as? String, let tk = answer["tk"] as? String else { throw AppleIDError.badAnswer("apple provisioning") }
                try await send(["ptm": ptm, "tk": tk])
            case "ProvisioningSuccess":
                guard let data = message["adi_pb"].flatMap({ Data(base64Encoded: $0) }) else { throw AppleIDError.badAnswer("anisette provisioning") }
                var done = identity
                done.provisioning = data
                store.save(done)
                return done
            default:
                // Such as "server busy". The next one gets its chance.
                throw AppleIDError.badAnswer("anisette setup, \((message["message"] ?? message["result"] ?? "").prefix(80))")
            }
        }
        throw AppleIDError.badAnswer("anisette provisioning")
    }

    private func heard(_ socket: URLSessionWebSocketTask) async throws -> URLSessionWebSocketTask.Message {
        do { return try await socket.receive() } catch {
            try Task.checkCancellation()
            throw AppleIDError.badAnswer("anisette setup")
        }
    }

    private func fromApple(_ url: URL, _ body: [String: String]?, _ identity: AnisetteIdentity, _ info: ClientInfo) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 10)
        let headers = [
            "Content-Type": "text/x-xml-plist", "Accept": "*/*", "User-Agent": Anisette.userAgent, "X-Mme-Client-Info": Anisette.clientInfo,
            "X-Apple-I-MD-LU": identity.localUser, "X-Mme-Device-Id": identity.deviceID,
            "X-Apple-I-SRL-NO": identity.serial ?? AnisetteIdentity.currentSerial,
            "X-Apple-I-Client-Time": Date.now.formatted(.iso8601), "X-Apple-I-TimeZone": "UTC", "X-Apple-Locale": "en_US"
        ]
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try PropertyListSerialization.data(fromPropertyList: ["Header": [:], "Request": body], format: .xml, options: 0)
        }
        let answer = try Plist.read(await web.data(request).0, from: "apple provisioning")
        return answer["Response"] as? [String: Any] ?? answer
    }
}

/// Asks one source after the other until one works.
actor AnisetteChain {
    private var sources: [any AnisetteSource]
    /// Says which one worked or did not, for the list of servers.
    private let report: @Sendable (String, _ milliseconds: Int?) async -> Void
    private var last: String?

    init(_ sources: [any AnisetteSource], report: @escaping @Sendable (String, Int?) async -> Void = { _, _ in }) {
        (self.sources, self.report) = (sources, report)
    }

    /// Another order or other servers. What worked last stays first.
    func use(_ new: [any AnisetteSource]) { sources = new }

    /// The one that worked goes to the end, because Apple did not like what it said.
    func moveOn() {
        guard let place = sources.firstIndex(where: { $0.id == last }) else { return }
        sources.append(sources.remove(at: place))
        last = nil
    }

    /// `another` is called once when the first one does not work.
    func fetch(another: @Sendable () async -> Void = {}) async throws -> Anisette {
        // What worked stays first while somebody signs in.
        let order = sources.filter { $0.id == last } + sources.filter { $0.id != last }
        var wasOffline = !order.isEmpty
        for (place, source) in order.enumerated() {
            try Task.checkCancellation()
            if place == 1 { await another() }
            let start = ContinuousClock.now
            do {
                let anisette = try await source.fetch()
                last = source.id
                await report(source.id, Int((ContinuousClock.now - start) / .milliseconds(1)))
                return anisette
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                if error as? AppleIDError != .offline { wasOffline = false }
                await report(source.id, nil)
            }
        }
        throw wasOffline ? AppleIDError.offline : AppleIDError.noAnisette
    }
}
