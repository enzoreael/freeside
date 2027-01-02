import Foundation
import Observation

/// The sources on this phone. Starts with the ones Freeside brings along and is saved after every change.
@Observable
final class SourceLibrary {
    private(set) var sources: [Source] = []
    private(set) var isRefreshing = false
    /// Sources that did not answer the last time they were read.
    private(set) var silent: Set<String> = []

    /// The source that was just removed.
    var gone: Gone?

    private let file = URL.applicationSupportDirectory.appending(path: "sources.json")

    init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Source].self, from: data) {
            sources = saved
        } else if !Sample.isEmpty {
            sources = Starter.all.filter(\.isIncluded).map(\.source)
        }
    }

    /// Reads a source so it can be looked at before it is added.
    func look(at text: String) async throws -> Source {
        guard let url = SourceReader.address(from: text) else { throw SourceError.address }
        guard !sources.contains(where: { $0.address == url.absoluteString }) else { throw SourceError.known }
        return try await SourceReader.read(url)
    }

    func add(_ source: Source) {
        guard !sources.contains(where: { $0.address == source.address }) else { return }
        sources.append(source)
        save()
    }

    func remove(_ source: Source) {
        guard let index = sources.firstIndex(where: { $0.address == source.address }) else { return }
        let old = sources.remove(at: index)
        silent.remove(source.address)
        save()
        gone = Gone(text: String(format: String(localized: "%@ is removed"), old.name)) { [weak self] in
            guard let self, !sources.contains(where: { $0.address == old.address }) else { return }
            sources.insert(old, at: min(index, sources.count))
            save()
        }
    }

    /// What is on this phone about an app, by its bundle ID. Installed apps and added IPAs get their page filled this way.
    func about(_ bundle: String) -> SourceApp? {
        for source in sources {
            if let app = source.apps.first(where: { $0.id == bundle }) { return app }
        }
        return nil
    }

    /// The line under a source's name.
    func state(of source: Source) -> (text: String, isGood: Bool) {
        let isNew = source.readAt == .distantPast
        if silent.contains(source.address) {
            return (isNew ? String(localized: "Couldn't load so pull down to try again")
                : String(localized: "Not answering so this may be old"), false)
        }
        return (isNew ? String(localized: "Loading") : source.count, true)
    }

    /// On launch. Also reads lists again that an older version saved without screenshots.
    func refreshIfOld() async {
        let isOld = sources.contains { $0.readAt < .now.addingTimeInterval(-6 * 3600) || $0.apps.contains { $0.shots == nil } }
        if isOld { await refresh() }
    }

    /// Reads all of them at once. One that does not answer keeps what it had.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await withTaskGroup(of: (String, Source?).self) { group in
            for address in sources.map(\.address) {
                guard let url = URL(string: address) else { continue }
                group.addTask { (address, try? await SourceReader.read(url)) }
            }
            for await (address, fresh) in group {
                if let fresh, let index = sources.firstIndex(where: { $0.address == address }) {
                    sources[index] = fresh
                    silent.remove(address)
                } else {
                    silent.insert(address)
                }
            }
        }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(sources).write(to: file, options: .atomic)
    }
}
