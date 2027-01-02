import Foundation
import UniformTypeIdentifiers

/// The tweaks that were added on this phone, in Documents/Tweaks. They stay when an app does not use them any more,
/// so they can be picked again for another one.
enum TweakFiles {
    enum Problem: Error {
        case notATweak, unreadable

        @MainActor var popup: Popup {
            switch self {
            case .notATweak: .problem(String(localized: "That isn't a tweak"),
                                      String(localized: "Pick a file that ends in .dylib or .deb"))
            case .unreadable: .problem(String(localized: "That file can't be opened"),
                                       String(localized: "Save it to your iPhone in the Files app and pick it again"))
            }
        }
    }

    static var types: [UTType] {
        let types = ["dylib", "deb"].compactMap { UTType(filenameExtension: $0) }
        return types.isEmpty ? [.data] : types
    }

    static var folder: URL { URL.documentsDirectory.appending(path: "Tweaks", directoryHint: .isDirectory) }

    /// Copies a file in and returns its name. The same name again replaces the older one.
    static func add(_ url: URL) throws(Problem) -> String {
        guard ["dylib", "deb"].contains(url.pathExtension.lowercased()) else { throw .notATweak }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent.replacing("/", with: "_").replacing(":", with: "_")
        let place = folder.appending(path: name)
        // Picked right out of our own folder. Replacing it would delete it.
        if url.standardizedFileURL == place.standardizedFileURL { return name }
        let files = FileManager.default
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
            try files.copyItem(at: url, to: place)
        } catch {
            throw .unreadable
        }
        return name
    }

    static var all: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".dylib") || $0.hasSuffix(".deb") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Puts it aside and hands back a way to restore it. iOS clears the temporary folder by itself.
    static func delete(_ name: String) -> (() -> Void)? {
        let files = FileManager.default
        let place = folder.appending(path: name)
        let aside = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)")
        guard (try? files.moveItem(at: place, to: aside)) != nil else { return nil }
        return {
            // A new one with the same name may be there by now. That one stays.
            if !files.fileExists(atPath: place.path) { try? files.moveItem(at: aside, to: place) }
        }
    }

    /// How big it is, or nil when the file is gone.
    static func size(_ name: String) -> String? {
        let values = try? folder.appending(path: name).resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize.map { Int64($0).formatted(.byteCount(style: .file)) }
    }
}
