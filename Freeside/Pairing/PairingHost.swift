import Foundation
import Network

/// Shows Freeside in the Settings of this iPhone as something to pair with, and waits until somebody did.
///
/// Nothing leaves the iPhone. Whoever connects from another device is turned away.
nonisolated final class PairingHost: Sendable {
    enum Update: Sendable {
        /// Settings shows it now.
        case ready
        case code(String)
        case wrongCode
        case paired(PairingFile)
        case failed(Problem)
    }

    enum Problem: Error, Sendable {
        /// iOS does not let Freeside into the local network.
        case notAllowed
        /// The conversation broke off. The text says where, for the log.
        case broken(String)
        case tooSlow
    }

    static let service = "_remotepairing-pairable-host._tcp"

    /// Ends after the pairing, after a failure that is final, or when nobody listens any more.
    static func run(for time: Duration = .seconds(300), onlyThisDevice: Bool = true) -> AsyncStream<Update> {
        AsyncStream { stream in
            let work = Work(stream, onlyThisDevice)
            work.start()
            let clock = Task {
                try await Task.sleep(for: time)
                work.end(.failed(.tooSlow))
            }
            stream.onTermination = { _ in
                clock.cancel()
                work.end(nil)
            }
        }
    }

    /// Everything happens on one queue.
    private final class Work: @unchecked Sendable {
        private let queue = DispatchQueue(label: "freeside.pairing")
        private let stream: AsyncStream<Update>.Continuation
        private let onlyThisDevice: Bool
        private var talk = PairingTalk()
        private var listener: NWListener?
        private var connection: NWConnection?
        private var buffer = Data()
        private var isOver = false
        /// Five wrong codes and it is over.
        private var misses = 0

        init(_ stream: AsyncStream<Update>.Continuation, _ onlyThisDevice: Bool) { (self.stream, self.onlyThisDevice) = (stream, onlyThisDevice) }

        func start() {
            queue.async { [self] in
                guard let listener = try? NWListener(using: .tcp) else { return finish(.failed(.broken("listener"))) }
                self.listener = listener
                listener.service = .init(name: talk.identifier, type: PairingHost.service, txtRecord: NWTXTRecord(talk.announcement))
                listener.serviceRegistrationUpdateHandler = { [weak self] change in
                    if case .add = change { self?.stream.yield(.ready) }
                }
                listener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    // -65570: the switch for the local network is off.
                    case .waiting(.dns(-65570)), .failed(.dns(-65570)), .waiting(.posix(.EPERM)): self?.finish(.failed(.notAllowed))
                    case .failed(let error): self?.finish(.failed(.broken("\(error)")))
                    default: break
                    }
                }
                listener.newConnectionHandler = { [weak self] in self?.take($0) }
                listener.start(queue: queue)
            }
        }

        func end(_ last: Update?) { queue.async { [self] in finish(last) } }

        private func finish(_ last: Update?) {
            guard !isOver else { return }
            isOver = true
            if let last { stream.yield(last) }
            listener?.cancel()
            let connection = connection
            // The last answer has to arrive before it closes.
            queue.asyncAfter(deadline: .now() + 1) { connection?.cancel() }
            stream.finish()
        }

        /// Settings opens a new one for every try.
        private func take(_ new: NWConnection) {
            guard !isOver, !onlyThisDevice || Self.isHere(new.endpoint) else { return new.cancel() }
            connection?.cancel()
            (connection, buffer) = (new, Data())
            talk.restart()
            new.start(queue: queue)
            listen(new)
        }

        private func listen(_ from: NWConnection) {
            from.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isDone, error in
                guard let self, from === connection, !isOver else { return }
                if let data { buffer += data }
                do {
                    while !isOver, let message = try PairingTalk.cut(&buffer) { try answer(message, from) }
                } catch {
                    // Settings may simply have been closed. Whoever taps there again gets a new try.
                    return from.cancel()
                }
                if isDone || error != nil { return from.cancel() }
                listen(from)
            }
        }

        private func answer(_ message: [String: Any], _ to: NWConnection) throws {
            let (reply, event) = try talk.answer(message)
            if let reply { to.send(content: reply, completion: .contentProcessed { _ in }) }
            switch event {
            case .code(let code): stream.yield(.code(code))
            case .wrongCode:
                misses += 1
                stream.yield(.wrongCode)
                if misses >= 5 { finish(.failed(.broken("too many wrong codes"))) }
            case .paired(let phone):
                guard DeviceIdentity.isValid(phone.udid), let file = try? PairingFile(key: talk.key, identifier: talk.identifier, peer: phone) else {
                    return finish(.failed(.broken("identity")))
                }
                finish(.paired(file))
            case nil: break
            }
        }

        /// Only this iPhone itself has one of its own addresses.
        private static func isHere(_ endpoint: NWEndpoint) -> Bool {
            guard case .hostPort(let host, _) = endpoint else { return false }
            let bytes: Data = switch host {
            case .ipv4(let address): address.rawValue
            case .ipv6(let address): address.asIPv4?.rawValue ?? address.rawValue
            default: Data()
            }
            var first: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&first) == 0 else { return false }
            defer { freeifaddrs(first) }
            for item in sequence(first: first, next: { $0?.pointee.ifa_next }) {
                guard let address = item?.pointee.ifa_addr else { continue }
                let mine: Data? = switch Int32(address.pointee.sa_family) {
                case AF_INET: address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Data($0) } }
                case AF_INET6: address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { place in
                    var data = withUnsafeBytes(of: place.pointee.sin6_addr) { Data($0) }
                    // iOS hides the number of the network in the middle of these.
                    if data[0] == 0xFE, data[1] & 0xC0 == 0x80 { (data[2], data[3]) = (0, 0) }
                    return data
                }
                default: nil
                }
                if mine == bytes { return true }
            }
            return false
        }
    }
}
