import Foundation

/// A place apps come from. Kept on the phone as it was last read.
struct Source: Identifiable, Hashable, Codable {
    var address: String
    var name: String
    var about: String?
    var art: String?
    var header: String?
    var website: String?
    var apps: [SourceApp]
    var readAt: Date

    var id: String { address }
    var count: String {
        apps.count == 1 ? String(localized: "1 app") : String(format: String(localized: "%@ apps"), String(apps.count))
    }
}

struct SourceApp: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var developer: String?
    var about: String?
    var art: String?
    var version: String?
    var bytes: Int?
    var download: String?
    var date: String?
    // Optional, because lists saved by an older version do not have them.
    var tagline: String?
    /// What the newest version changes.
    var news: String?
    var minimum: String?
    /// Addresses of screenshots.
    var shots: [String]?

    var line: String {
        let maker = developer.flatMap { $0.isEmpty ? nil : $0 }
        let number = version.flatMap { $0.isEmpty ? nil : $0 }
        return switch (number, maker) {
        case let (number?, maker?): String(format: String(localized: "%@ by %@"), number, maker)
        case let (number?, nil): String(format: String(localized: "Version %@"), number)
        case let (nil, maker?): String(format: String(localized: "By %@"), maker)
        case (nil, nil): ""
        }
    }

    var size: String? {
        bytes.flatMap { $0 > 0 ? $0.formatted(.byteCount(style: .file)) : nil }
    }
}

// MARK: - Reading

enum SourceError: LocalizedError {
    case address, offline, silent, missing, notASource, known

    var errorDescription: String? {
        switch self {
        case .address: String(localized: "Use a link that starts with https")
        case .offline: String(localized: "You're offline so check your internet first")
        case .silent: String(localized: "This source isn't answering so try again later")
        case .missing: String(localized: "There's nothing at this link so check it for typos")
        case .notASource: String(localized: "This link opens but it isn't a source")
        case .known: String(localized: "You already have this source")
        }
    }
}

/// Reads sources in the AltStore format, which SideStore and Feather use too.
enum SourceReader {
    /// Takes a plain address or an altstore, sidestore or feather link.
    static func address(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = URLComponents(string: text), let scheme = link.scheme?.lowercased(),
           !["https", "http"].contains(scheme), link.host != nil || !link.path.isEmpty {
            guard ["altstore", "altstore-classic", "sidestore", "feather"].contains(scheme) else { return nil }
            if let inner = link.queryItems?.first(where: { $0.name == "url" })?.value {
                text = inner
            } else if let start = text.range(of: "source/") {
                text = String(text[start.upperBound...])
            } else {
                return nil
            }
        }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.scheme?.lowercased() == "https",
              let host = url.host(), host.contains(".") else { return nil }
        return url
    }

    static func read(_ url: URL) async throws -> Source {
        var request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard 200..<300 ~= status else { throw [404, 410].contains(status) ? SourceError.missing : .silent }
            data = body
        } catch let error as CancellationError {
            throw error
        } catch let error as SourceError {
            throw error
        } catch let error as URLError {
            throw switch error.code {
            case .notConnectedToInternet, .dataNotAllowed: SourceError.offline
            case .cannotFindHost: SourceError.missing
            default: SourceError.silent
            }
        } catch {
            throw SourceError.silent
        }
        return try decode(data, address: url.absoluteString)
    }

    static func decode(_ data: Data, address: String) throws -> Source {
        guard let file = try? JSONDecoder().decode(SourceFile.self, from: data) else { throw SourceError.notASource }
        return Source(
            address: address,
            name: file.name,
            about: file.subtitle ?? file.description,
            art: file.iconURL ?? file.apps.items.first?.iconURL,
            header: file.headerURL,
            website: file.website,
            apps: file.apps.items.map { app in
                let latest = app.versions?.items.first
                return SourceApp(
                    id: app.bundleIdentifier, name: app.name, developer: app.developerName,
                    about: app.localizedDescription, art: app.iconURL,
                    version: latest?.version ?? app.version, bytes: latest?.size ?? app.size,
                    download: latest?.downloadURL ?? app.downloadURL, date: latest?.date ?? app.versionDate,
                    tagline: app.subtitle, news: latest?.localizedDescription ?? app.versionDescription,
                    minimum: latest?.minOSVersion, shots: app.screenshots?.items ?? app.screenshotURLs?.items ?? []
                )
            },
            readAt: .now
        )
    }
}

/// The parts of the file Freeside uses. Older sources keep the version on the app itself.
private struct SourceFile: Decodable {
    struct App: Decodable {
        struct Version: Decodable {
            var version: String
            var date: String?
            var size: Int?
            var downloadURL: String?
            var localizedDescription: String?
            var minOSVersion: String?
        }

        var name: String
        var bundleIdentifier: String
        var developerName: String?
        var subtitle: String?
        var localizedDescription: String?
        var iconURL: String?
        var versions: Forgiving<Version>?
        var version: String?
        var versionDate: String?
        var versionDescription: String?
        var screenshots: Screenshots?
        var screenshotURLs: Screenshots?
        var size: Int?
        var downloadURL: String?
    }

    var name: String
    var subtitle: String?
    var description: String?
    var iconURL: String?
    var headerURL: String?
    var website: String?
    var apps: Forgiving<App>
}

/// Screenshots come as addresses, as entries with an address, or as one list per device. Only those for the iPhone count.
/// Whatever else stands there is left out and never costs the app.
private struct Screenshots: Decodable {
    private struct Shot: Decodable {
        private enum Key: String, CodingKey { case imageURL }
        let address: String

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                address = text
            } else {
                address = try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .imageURL)
            }
        }
    }

    private struct Devices: Decodable { var iphone: Forgiving<Shot>? }

    let items: [String]

    init(from decoder: Decoder) throws {
        let list = (try? Forgiving<Shot>(from: decoder)) ?? (try? Devices(from: decoder))?.iphone
        items = (list?.items ?? []).map(\.address).filter { $0.hasPrefix("https://") }
    }
}

/// One broken entry never costs the whole list.
private struct Forgiving<Item: Decodable>: Decodable {
    private struct Skip: Decodable {}
    var items: [Item] = []

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        while !list.isAtEnd {
            if let item = try? list.decode(Item.self) { items.append(item) } else { _ = try list.decode(Skip.self) }
        }
    }
}
