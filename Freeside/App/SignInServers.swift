import SwiftUI

/// Apple only lets a device sign in that can prove it is one ("anisette" data). Public servers create that proof.
/// They never get the email or the password. With `SignInServers.phoneSource` the iPhone does it itself and they are the backup.
struct SignInServer: Identifiable, Hashable, Codable {
    let name: String
    let address: String
    var isMine = false
    var id: String { address }

    /// No server at all: the iPhone does it.
    static let phone = SignInServer(name: String(localized: "This iPhone"), address: "phone")
    /// Without the https, that is on all of them.
    var host: String { URL(string: address)?.host() ?? address }
}

/// Finds a way to sign in that works. When one does not, the next one is taken, and nobody has to do anything.
///
/// The order: the server that was chosen, whatever worked last, this iPhone, then the fastest server.
/// With `Samples` nothing is asked for real and `answer` makes the times up.
@Observable
final class SignInServers {
    static let shared = SignInServers()

    /// Creates the proof on this iPhone. Needs Apple's own libraries, which cannot come with Freeside, so there is none for now.
    /// Whoever has a source sets it at the start, and it goes first by itself.
    static var phoneSource: (any AnisetteSource)?
    var hasPhone: Bool { Samples.isOn || Self.phoneSource != nil }

    @ObservationIgnored private var made: [SignInServer.ID: AnisetteServer] = [:]
    @ObservationIgnored private let web = WebSession()

    /// The real ones, best one first.
    var sources: [any AnisetteSource] {
        order.compactMap { server in
            if server == .phone { return Self.phoneSource }
            if let known = made[server.id] { return known }
            guard let url = URL(string: server.address), url.scheme == "https" else { return nil }
            let new = AnisetteServer(address: url, store: AppleKeychain(), web: web)
            made[server.id] = new
            return new
        }
    }

    /// What happened with one while signing in.
    func note(_ id: SignInServer.ID, _ milliseconds: Int?) {
        if let milliseconds {
            (health[id], last) = (.works(ms: milliseconds), id)
            save()
        } else { health[id] = .silent }
    }

    private struct Saved: Codable { var mine: [SignInServer]; var chosen: String?; var last: String? }
    private static let key = "sign-in-servers"

    private init() {
        guard !Samples.isOn, let saved = UserDefaults.standard.data(forKey: Self.key).flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }) else { return }
        // The last one first: setting the chosen one saves all three.
        (mine, last) = (saved.mine, saved.last)
        chosen = saved.chosen
    }

    private func save() {
        guard !Samples.isOn else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(Saved(mine: mine, chosen: chosen, last: last)), forKey: Self.key)
    }

    enum Health: Hashable { case checking, works(ms: Int), silent }

    /// Comes with the app, so there is something without internet too. The real app adds the full list from
    /// https://servers.sidestore.io/servers.json and only takes those with https.
    static let known: [SignInServer] = [
        // A real Mac. It answered while the others were busy at the end of 2026.
        .init(name: "jkcoxson", address: "https://mac-ani.jkcoxson.com"),
        .init(name: "SideStore", address: "https://ani.sidestore.io"),
        .init(name: "SideStore 2", address: "https://ani.sidestore.app"),
        .init(name: "SideStore 3", address: "https://new.ani.sidestore.io"),
        .init(name: "iDH Server", address: "https://ani.idevicehacked.com"),
        .init(name: "neoarz", address: "https://ani.neoarz.com"),
        .init(name: "WE. Studio", address: "https://anisette.wedotstud.io"),
        .init(name: "owoellen", address: "https://ani.owoellen.rocks")
    ]

    private(set) var mine: [SignInServer] = []
    private(set) var health: [SignInServer.ID: Health] = [:]
    /// A server that goes first. Nil means this iPhone does. The others stay the backup either way.
    var chosen: SignInServer.ID? { didSet { save() } }
    /// The one that worked last. Staying with it matters: with a new one Apple may ask for a code again.
    private(set) var last: SignInServer.ID?

    var all: [SignInServer] { mine + Self.known }
    var chosenName: String {
        all.first { $0.id == chosen }?.name
            ?? (hasPhone ? String(localized: "Only as backup") : String(localized: "Automatic"))
    }

    /// Everything there is, best one first.
    var order: [SignInServer] {
        func rank(_ server: SignInServer) -> Int {
            if server.id == chosen { return -2 }
            if server.id == last, health[server.id] != .silent { return -1 }
            if server == .phone { return 0 }
            return switch health[server.id] {
            case .works(let ms): ms
            case .checking, nil: 5_000
            case .silent: 10_000
            }
        }
        return ((hasPhone ? [.phone] : []) + all).enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// The first one that works. `another` is called when it moves on, so the sheet can say so.
    func find(another: () -> Void) async -> SignInServer? {
        for (index, server) in order.enumerated() {
            if Task.isCancelled { return nil }
            if index == 1 { another() }
            if let ms = await answer(server) {
                (health[server.id], last) = (.works(ms: ms), server.id)
                return server
            }
            health[server.id] = .silent
        }
        return nil
    }

    /// All at once. Each one says how it is as soon as it knows.
    func check() async {
        let asked: [Task<Void, Never>] = all.map { server in Task { await look(at: server) } }
        for one in asked { await one.value }
    }

    private func look(at server: SignInServer) async {
        health[server.id] = .checking
        if let ms = await answer(server) { health[server.id] = .works(ms: ms) } else { health[server.id] = .silent }
    }

    enum AddProblem: Error { case notAnAddress, known }

    /// "ani.example.com" is enough. Only https, because the proof goes over it.
    func add(_ text: String) throws(AddProblem) -> SignInServer {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.scheme == "https", let host = url.host(), host.contains("."), !host.hasSuffix(".") else { throw .notAnAddress }
        guard !all.contains(where: { $0.address == text }) else { throw .known }
        let server = SignInServer(name: host, address: text, isMine: true)
        mine.insert(server, at: 0)
        chosen = server.id
        Task { await look(at: server) }
        return server
    }

    func remove(_ server: SignInServer) {
        mine.removeAll { $0 == server }
        made[server.id] = nil
        save()
        if chosen == server.id { chosen = nil }
    }

    func bringBack(_ server: SignInServer, wasChosen: Bool) {
        if !mine.contains(server) { mine.insert(server, at: 0) }
        save()
        if wasChosen { chosen = server.id }
    }

    /// Whether it is there at all. Asks for nothing that has to do with anybody.
    private func answer(_ server: SignInServer) async -> Int? {
        if Samples.isOn { return await pretend(server) }
        guard let url = URL(string: server.address), url.scheme == "https" else { return nil }
        let start = ContinuousClock.now
        guard let (data, response) = try? await web.data(URLRequest(url: url.appending(path: "v3/client_info"), timeoutInterval: 4)),
              response.statusCode == 200, data.range(of: Data("client_info".utf8)) != nil else { return nil }
        return Int((ContinuousClock.now - start) / .milliseconds(1))
    }

    /// Made up. "-servers backup" shows what happens when the iPhone cannot do it, "-servers none" when nothing works.
    private func pretend(_ server: SignInServer) async -> Int? {
        let down: Bool = switch UserDefaults.standard.string(forKey: "servers") {
        case "none": true
        case "backup": server == .phone || server.address == Self.known[0].address
        default: server.name == "WE. Studio"
        }
        let ms = 90 + server.address.utf8.reduce(0) { ($0 * 31 + Int($1)) % 700 }
        try? await Task.sleep(for: .milliseconds(down ? 900 : ms))
        return down ? nil : ms
    }
}
