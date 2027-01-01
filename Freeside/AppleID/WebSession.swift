import Foundation

/// Every request of this folder goes through here: no cookies, no cache, nothing on the disk, and nothing is ever logged.
nonisolated final class WebSession: Sendable {
    private let session: URLSession

    init(_ configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 25
        session = URLSession(configuration: configuration)
    }

    func data(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw AppleIDError.badAnswer(request.url?.host() ?? "server") }
            return (data, response)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .dataNotAllowed, .networkConnectionLost: throw AppleIDError.offline
            default: throw AppleIDError.badAnswer(request.url?.host() ?? "server")
            }
        }
    }

    func socket(_ url: URL) -> URLSessionWebSocketTask { session.webSocketTask(with: url) }
}

nonisolated enum Plist {
    static func read(_ data: Data, from place: String) throws -> [String: Any] {
        if let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] { return value }
        // Some come without the first lines.
        let whole = Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\">".utf8) + data + Data("</plist>".utf8)
        if let value = try? PropertyListSerialization.propertyList(from: whole, format: nil) as? [String: Any] { return value }
        throw AppleIDError.badAnswer(place)
    }

    /// Apple writes numbers as text now and then.
    static func number(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Int.init) }
}
