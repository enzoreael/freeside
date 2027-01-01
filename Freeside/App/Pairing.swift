import Network
import SwiftUI

/// Whether Freeside knows this iPhone, and the way to change that. Apple writes the ID of the iPhone into every profile and iOS does not
/// tell it to apps, so it comes from a pairing file. From iOS 27 on Freeside makes that file itself.
@Observable
final class Pairing {
    static let shared = Pairing()

    enum Stage: Equatable {
        case idle
        /// Settings shows Freeside in a moment.
        case starting
        case waiting
        case code(String)
        case paired
    }

    /// Said in the line under the title.
    enum Problem: String, Error {
        case wrongCode = "That code wasn't right so tap Pair again"
        case noWiFi = "Join a Wi-Fi first and try again"
        case notAllowed = "Allow Local Network for Freeside first"
        case tooSlow = "That took too long so start again"
        case broken = "That didn't work so start again"
        // About a file that was picked.
        case unreadable = "That file can't be opened"
        case notPairing = "That isn't a pairing file"
        case withoutID = "That file doesn't say which iPhone it's for"
        case notSaved = "That couldn't be saved"
    }

    private(set) var stage = Stage.idle
    private(set) var problem: Problem?
    private(set) var isKnown = false
    /// There is a file that can be replaced or removed. Without one Freeside may still know the iPhone, from its own profile.
    private(set) var hasFile = false
    /// Writes into the log. Never the code, a key or the ID.
    @ObservationIgnored var trace: ((String) -> Void)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let awake = KeepAwake()

    /// Settings can only do it since iOS 27. "-pairs-here YES" tries it on an older simulator.
    let canCreate: Bool = {
        #if DEBUG
        if Samples.isOn || UserDefaults.standard.bool(forKey: "pairs-here") { return true }
        #endif
        if #available(iOS 27, *) { return true }
        return false
    }()

    private init() {
        if Samples.isOn { isKnown = UserDefaults.standard.string(forKey: "pairing") == nil } else { look() }
        hasFile = Samples.isOn ? isKnown : hasFile
    }

    private func look() { (isKnown, hasFile) = (DeviceIdentity.udid() != nil, FileManager.default.fileExists(atPath: PairingFile.place().path)) }

    // MARK: Making one

    func start() {
        guard work == nil else { return }
        (stage, problem) = (.starting, nil)
        work = Task {
            if Samples.isOn { await pretend() } else { await pair() }
            work = nil
        }
    }

    /// Also when the sheet closes, so no code turns up later.
    func stop() {
        work?.cancel()
        work = nil
        if stage != .paired { stage = .idle }
        problem = nil
        leave()
    }

    /// For the next time.
    func reset() { if work == nil { (stage, problem) = (.idle, nil) } }

    private func leave() {
        awake.stop()
        CodeNote.remove()
    }

    private func pair() async {
        guard await Self.hasWiFi() else { return fail(.noWiFi) }
        await CodeNote.ask()
        guard !Task.isCancelled else { return }
        awake.start()
        defer { leave() }
        trace?("pairing: waiting in settings")
        for await update in PairingHost.run() {
            guard !Task.isCancelled else { return }
            switch update {
            case .ready: stage = .waiting
            case .code(let code):
                (stage, problem) = (.code(code), nil)
                CodeNote.show(code)
                trace?("pairing: code shown")
            case .wrongCode:
                (stage, problem) = (.waiting, .wrongCode)
                CodeNote.remove()
                trace?("pairing: wrong code")
            case .paired(let file):
                do { try file.save() } catch { return fail(.notSaved) }
                trace?("pairing: done")
                look()
                stage = .paired
            case .failed(let why):
                trace?("pairing: \(why)")
                let problem: Problem = switch why {
                case .notAllowed: .notAllowed
                case .tooSlow: .tooSlow
                case .broken: .broken
                }
                fail(problem)
            }
        }
    }

    private func fail(_ problem: Problem) { (stage, self.problem) = (.idle, problem) }

    private static func hasWiFi() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        for await path in monitor {
            #if targetEnvironment(simulator)
            return path.status == .satisfied
            #else
            // Also without internet. A hotspot of this iPhone counts, it is a network too.
            return path.availableInterfaces.contains { $0.type == .wifi } || path.usesInterfaceType(.wifi)
            #endif
        }
        return false
    }

    /// "-pairing needed" goes well, "wrong" has a wrong code first, "slow" and "wifi" fail.
    private func pretend() async {
        func wait(_ time: Double) async -> Bool { (try? await Task.sleep(for: .seconds(time))) != nil }
        let way = UserDefaults.standard.string(forKey: "pairing")
        guard await wait(0.7) else { return }
        if way == "wifi" { return fail(.noWiFi) }
        stage = .waiting
        guard await wait(3) else { return }
        if way == "slow" { return fail(.tooSlow) }
        stage = .code("482951")
        guard await wait(4) else { return }
        if way == "wrong" {
            (stage, problem) = (.waiting, .wrongCode)
            guard await wait(3) else { return }
            (stage, problem) = (.code("730164"), nil)
            guard await wait(4) else { return }
        }
        (stage, isKnown, hasFile) = (.paired, true, true)
    }

    // MARK: One that is there

    /// Checks it first, so a wrong one never takes the place of a good one.
    func add(_ url: URL) {
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        do {
            guard let data = try? Data(contentsOf: url) else { throw PairingFile.Problem.unreadable }
            try PairingFile(data).save()
            stop()
            look()
            if Samples.isOn { (isKnown, hasFile) = (true, true) }
            (stage, problem) = (.paired, nil)
            trace?("pairing: file added")
        } catch {
            problem = switch error as? PairingFile.Problem {
            case .unreadable: .unreadable
            case .notPairing: .notPairing
            case .withoutID: .withoutID
            case nil: .notSaved
            }
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: PairingFile.place())
        if Samples.isOn { (isKnown, hasFile) = (false, false) } else { look() }
        reset()
    }

    /// iOS lets no app open Developer Mode itself, so this is as close as it gets. The steps say where to go from there.
    static func openSettings() {
        let places = ["App-prefs:", UIApplication.openSettingsURLString].compactMap(URL.init(string:))
        func open(_ rest: ArraySlice<URL>) {
            guard let next = rest.first else { return }
            UIApplication.shared.open(next) { if !$0 { open(rest.dropFirst()) } }
        }
        open(places[...])
    }
}
