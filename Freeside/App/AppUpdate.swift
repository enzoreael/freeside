import Foundation
import Observation

/// Checks GitHub Releases for a newer Freeside version and keeps the reminder
/// state for the current launch.
@Observable
final class AppUpdate {
    struct Release: Equatable {
        let version: String
        let url: URL
    }

    private(set) var available: Release?
    private(set) var currentVersion: String
    var showsSheet = false

    @ObservationIgnored private var didCheck = false

    init() {
        currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var hasUpdate: Bool { available != nil }
    var latestVersion: String { available?.version ?? "" }
    var releaseURL: URL {
        available?.url ?? URL(string: "https://github.com/enzoreael/freeside/releases/latest")!
    }

    /// Asks GitHub for the latest published release once per launch. Network
    /// errors, rate limits and malformed tags stay silent.
    func check() async {
        guard !didCheck else { return }
        didCheck = true
        guard let url = URL(string: "https://api.github.com/repos/enzoreael/freeside/releases/latest") else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Freeside/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return }
            let release = try JSONDecoder().decode(ReleaseResponse.self, from: data)
            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard let remote = Version(latest), let current = Version(currentVersion), remote > current else { return }
            let page = URL(string: release.htmlURL)
                ?? URL(string: "https://github.com/enzoreael/freeside/releases/latest")!
            available = Release(version: latest, url: page)
            showsSheet = true
        } catch {
            // Offline when the app opened: try again the next time it becomes active.
            didCheck = false
        }
    }

    func dismiss() {
        showsSheet = false
    }

    private struct ReleaseResponse: Decodable {
        let tagName: String
        let htmlURL: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    private struct Version: Comparable {
        let parts: [Int]

        init?(_ raw: String) {
            let nums = raw.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) }
            guard !nums.isEmpty, nums.allSatisfy({ $0 != nil }) else { return nil }
            parts = nums.map { $0! }
        }

        static func < (a: Version, b: Version) -> Bool {
            let count = max(a.parts.count, b.parts.count)
            for i in 0..<count {
                let av = i < a.parts.count ? a.parts[i] : 0
                let bv = i < b.parts.count ? b.parts[i] : 0
                if av != bv { return av < bv }
            }
            return false
        }
    }
}
