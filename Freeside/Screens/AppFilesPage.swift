import SwiftUI
import UIKit
import ImageIO
import Security

// MARK: - Models and file work

nonisolated struct AppFileEntry: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date?
    /// True when the file has no image extension but its first bytes are an image.
    var sniffedImage = false

    var id: String { url.path }
    var isImage: Bool { !isDirectory && (AppFiles.imageExtensions.contains(url.pathExtension.lowercased()) || sniffedImage) }
    var isText: Bool { !isDirectory && AppFiles.textExtensions.contains(url.pathExtension.lowercased()) }
    var sizeText: String { AppFiles.sizeText(size) }
}

nonisolated struct AppFileImage: Sendable {
    let image: UIImage
    let width: Int
    let height: Int
}

nonisolated enum AppFilePreviewKind: Sendable {
    case image(AppFileImage)
    case text(String, truncated: Bool)
    case other
}

/// Reading, previewing and removing files inside an installed app's data container.
/// Runs off the main thread: containers can hold thousands of cached images.
nonisolated enum AppFiles {
    static let metadataName = ".com.apple.mobile_container_manager.metadata.plist"
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff", "ico"]
    static let textExtensions: Set<String> = ["txt", "text", "log", "plist", "json", "xml", "strings", "md", "csv", "html", "htm", "css", "js", "conf", "ini", "yaml", "yml"]

    enum ClearMode: Sendable {
        case cache, data
    }

    struct ClearResult: Sendable {
        var removed = 0
        var freed: Int64 = 0
        var failed = 0
        var firstError: String?
        var containerFound = true
        var ok: Bool { containerFound && failed == 0 }
    }

    struct Listing: Sendable {
        var entries: [AppFileEntry] = []
        var error: String?
    }

    static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    static func looksLikeImage(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 16)) ?? Data()
        let b = [UInt8](data)
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return true }
        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return true }
        if b.count >= 6, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return true }
        if b.count >= 12, b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46, b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return true }
        if b.count >= 12, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { return true }
        if b.count >= 2, b[0] == 0x42, b[1] == 0x4D { return true }
        return false
    }

    // MARK: Remembered containers

    private static let mapFileName = ".freeside_app_containers.json"
    private static let mapLock = NSLock()

    private static func containerRoot() -> URL {
        URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application", isDirectory: true)
    }

    private static func loadMap() -> [String: String] {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return [:] }
        let url = docs.appendingPathComponent(mapFileName)
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    private static func saveMap(_ map: [String: String]) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? data.write(to: docs.appendingPathComponent(mapFileName), options: .atomic)
    }

    private static func cachedContainer(for bundleID: String) -> URL? {
        mapLock.lock()
        defer { mapLock.unlock() }
        var map = loadMap()
        guard let uuid = map[bundleID], !uuid.isEmpty else { return nil }
        let dir = containerRoot().appendingPathComponent(uuid, isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue { return dir }
        map.removeValue(forKey: bundleID)
        saveMap(map)
        return nil
    }

    /// Stores the container so cache/data can still be cleared after the app's
    /// own preference and cache files are gone.
    static func rememberContainer(_ dir: URL, for bundleID: String) {
        guard !bundleID.isEmpty, !dir.lastPathComponent.isEmpty else { return }
        mapLock.lock()
        defer { mapLock.unlock() }
        var map = loadMap()
        if map[bundleID] != dir.lastPathComponent {
            map[bundleID] = dir.lastPathComponent
            saveMap(map)
        }
    }

    /// Resolves the data container using LaunchServices first, then the app's
    /// own files, then the container remembered from an earlier lookup.
    @MainActor static func resolve(bundleID: String) async -> URL? {
        if let path = await DeviceService.shared.appDataPath(bundleID: bundleID), !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            rememberContainer(url, for: bundleID)
            return url
        }
        return await container(for: bundleID)
    }

    /// Finds the app's data container. The container metadata plist is root-only
    /// (mode 600) and LaunchServices only exposes the calling app's own proxy, so
    /// containers are matched by the app's own preference or cache entries, which
    /// are named after its installed bundle ID. Once found the container is
    /// remembered, so later cache/data clearing still works after those files
    /// have been removed.
    @concurrent static func container(for bundleID: String) async -> URL? {
        guard !bundleID.isEmpty else { return nil }
        let fm = FileManager.default
        let root = containerRoot()
        let cached = cachedContainer(for: bundleID)
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return cached }
        let candidates = [
            "Library/Preferences/\(bundleID).plist",
            "Library/Caches/\(bundleID)",
            "Library/HTTPStorages/\(bundleID)",
            "Library/WebKit/\(bundleID)",
            "Library/Application Support/\(bundleID)",
            "Library/Saved Application State/\(bundleID).savedState",
            "Documents/\(bundleID)"
        ]
        let lowered = bundleID.lowercased()
        var loose: URL?
        for dir in dirs {
            for rel in candidates {
                if fm.fileExists(atPath: dir.appendingPathComponent(rel).path) {
                    rememberContainer(dir, for: bundleID)
                    return dir
                }
            }
            if loose == nil {
                for sub in ["Library/Preferences", "Library/Caches", "Library/HTTPStorages"] {
                    let names = (try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent(sub).path)) ?? []
                    if names.contains(where: { $0.lowercased().hasPrefix(lowered) }) {
                        loose = dir
                        break
                    }
                }
            }
        }
        if let loose {
            rememberContainer(loose, for: bundleID)
            return loose
        }
        return cached
    }

    @concurrent static func list(_ directory: URL) async -> Listing {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir) else {
            return Listing(entries: [], error: String(localized: "This folder is not there anymore"))
        }
        guard isDir.boolValue else { return Listing(entries: [], error: String(localized: "Not a folder")) }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        do {
            let urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            let entries = urls.compactMap { url -> AppFileEntry? in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let isDirectory = (values?.isDirectory ?? false) && !(values?.isSymbolicLink ?? false)
                let size = Int64(values?.fileSize ?? 0)
                let ext = url.pathExtension.lowercased()
                var sniffed = false
                if !isDirectory, size > 0, size <= 20_000_000, !imageExtensions.contains(ext), !textExtensions.contains(ext),
                   ext.isEmpty || ["cache", "dat", "bin", "img", "tmp", "thumb"].contains(ext) {
                    sniffed = looksLikeImage(url)
                }
                return AppFileEntry(url: url, name: url.lastPathComponent, isDirectory: isDirectory,
                                    size: size, modified: values?.contentModificationDate, sniffedImage: sniffed)
            }.sorted { a, b in
                if a.isDirectory != b.isDirectory { return a.isDirectory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return Listing(entries: entries, error: nil)
        } catch {
            let error = String(format: String(localized: "Couldn't read this folder: %@"), error.localizedDescription)
            return Listing(entries: [], error: error)
        }
    }

    @concurrent static func totalSize(_ directory: URL) async -> Int64 {
        sizeSync(directory)
    }

    static func sizeSync(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        if !isDir.boolValue {
            let values = try? url.resourceValues(forKeys: keys)
            return values?.isSymbolicLink == true ? 0 : Int64(values?.fileSize ?? 0)
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isRegularFile == true, values?.isSymbolicLink != true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    // MARK: Clearing

    /// Bundle IDs of the app's extensions, which can have data containers of
    /// their own.
    static func extensionBundleIDs(forAppAt appPath: String?) -> [String] {
        guard let appPath, !appPath.isEmpty else { return [] }
        let fm = FileManager.default
        let plugIns = URL(fileURLWithPath: appPath, isDirectory: true).appendingPathComponent("PlugIns", isDirectory: true)
        let dirs = (try? fm.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var out: [String] = []
        for dir in dirs {
            let plistURL = dir.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let bid = plist["CFBundleIdentifier"] as? String, !bid.isEmpty else { continue }
            out.append(bid)
        }
        return out
    }

    static func groupIdentifiers(in container: URL) -> [String] {
        let fm = FileManager.default
        var ids = Set<String>()
        for sub in ["Library/Preferences", "Library/Caches", "Library/HTTPStorages"] {
            let names = (try? fm.contentsOfDirectory(atPath: container.appendingPathComponent(sub).path)) ?? []
            for name in names {
                var value = name
                if value.hasSuffix(".plist") { value = String(value.dropLast(6)) }
                if value.hasPrefix("group.") { ids.insert(value) }
            }
        }
        let fake = (try? fm.contentsOfDirectory(atPath: container.appendingPathComponent("Documents/FakeGroupContainers").path)) ?? []
        for name in fake where name.hasPrefix("group.") { ids.insert(name) }
        return Array(ids)
    }

    private static func groupRoot() -> URL {
        URL(fileURLWithPath: "/private/var/mobile/Containers/Shared/AppGroup", isDirectory: true)
    }

    static func groupContainer(for groupID: String) -> URL? {
        guard !groupID.isEmpty else { return nil }
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: groupRoot(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        let candidates = [
            "Library/Preferences/\(groupID).plist",
            "Library/Caches/\(groupID)",
            "Library/HTTPStorages/\(groupID)",
            "Library/Application Support/\(groupID)"
        ]
        let lowered = groupID.lowercased()
        var loose: URL?
        for dir in dirs {
            for rel in candidates where fm.fileExists(atPath: dir.appendingPathComponent(rel).path) { return dir }
            if loose == nil {
                let names = (try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("Library/Preferences").path)) ?? []
                if names.contains(where: { $0.lowercased().hasPrefix(lowered) }) { loose = dir }
            }
        }
        return loose
    }

    private static func cachedGroupDirs(for bundleID: String) -> [URL] {
        guard !bundleID.isEmpty else { return [] }
        mapLock.lock()
        defer { mapLock.unlock() }
        var map = loadMap()
        let key = "groups:\(bundleID)"
        guard let stored = map[key], !stored.isEmpty else { return [] }
        let parts = stored.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        var dirs: [URL] = []
        var kept: [String] = []
        for uuid in parts {
            let dir = groupRoot().appendingPathComponent(uuid, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue {
                dirs.append(dir)
                kept.append(uuid)
            }
        }
        if kept.count != parts.count {
            map[key] = kept.joined(separator: ",")
            saveMap(map)
        }
        return dirs
    }

    private static func rememberGroupDir(_ dir: URL, for bundleID: String) {
        guard !bundleID.isEmpty, !dir.lastPathComponent.isEmpty else { return }
        mapLock.lock()
        defer { mapLock.unlock() }
        var map = loadMap()
        let key = "groups:\(bundleID)"
        var uuids = (map[key] ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        if !uuids.contains(dir.lastPathComponent) {
            uuids.append(dir.lastPathComponent)
            map[key] = uuids.joined(separator: ",")
            saveMap(map)
        }
    }

    static func clearAllContents(of container: URL) -> ClearResult {
        let fm = FileManager.default
        var result = ClearResult()
        let urls = (try? fm.contentsOfDirectory(at: container, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])) ?? []
        for url in urls where url.lastPathComponent != metadataName {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isDirectory == true, values?.isSymbolicLink != true {
                merge(removeChildrenSync(of: url), into: &result)
            } else {
                let freed = sizeSync(url)
                do {
                    try fm.removeItem(at: url)
                    result.removed += 1
                    result.freed += freed
                } catch {
                    result.failed += 1
                    if result.firstError == nil { result.firstError = error.localizedDescription }
                }
            }
        }
        return result
    }

    static func clearCacheContents(of container: URL) -> ClearResult {
        let fm = FileManager.default
        var result = ClearResult()
        for rel in ["Library/Caches", "tmp"] {
            let dir = container.appendingPathComponent(rel, isDirectory: true)
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            merge(removeChildrenSync(of: dir), into: &result)
        }
        return result
    }

    /// Caches kept outside the app's data container. Failures here do not fail
    /// the whole clear; most apps do not have these folders.
    static func bestEffortExternalClear(bundleID: String) -> (removed: Int, freed: Int64) {
        guard !bundleID.isEmpty else { return (0, 0) }
        var removed = 0
        var freed: Int64 = 0
        for path in [
            "/private/var/mobile/Library/Caches/\(bundleID)",
            "/private/var/mobile/Library/HTTPStorages/\(bundleID)",
            "/private/var/mobile/Library/WebKit/\(bundleID)"
        ] {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            let r = removeChildrenSync(of: URL(fileURLWithPath: path, isDirectory: true))
            removed += r.removed
            freed += r.freed
        }
        return (removed, freed)
    }

    static let clearKeychainMarker = ".freeside_clear_keychain"

    /// Bundle IDs and App IDs that identify the app inside keychain item
    /// attributes. Sideloaded apps on one team can share one access group, so
    /// matching the target's identifiers keeps other apps' items untouched.
    static func keychainIdentifiers(bundleID: String, teamID: String, signedAppID: String) -> [String] {
        var ids = Set<String>()
        func add(_ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { ids.insert(trimmed) }
        }
        add(bundleID)
        add(signedAppID)
        if !teamID.isEmpty {
            let suffix = ".\(teamID)"
            if bundleID.hasSuffix(suffix) { add(String(bundleID.dropLast(suffix.count))) }
            let prefix = "\(teamID)."
            if signedAppID.hasPrefix(prefix) {
                let rest = String(signedAppID.dropFirst(prefix.count))
                add(rest)
                if rest.hasSuffix(suffix) { add(String(rest.dropLast(suffix.count))) }
            }
        }
        return ids.map { $0.lowercased() }.sorted()
    }

    /// Tells the app's injected runtime shim to delete its private keychain
    /// group items before the app starts next time. Freeside cannot delete
    /// those items itself because they live in the app's own keychain group.
    static func writeKeychainClearMarker(in container: URL, identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        let docs = container.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let text = identifiers.joined(separator: "\n") + "\n"
        try? text.data(using: .utf8)?.write(to: docs.appendingPathComponent(clearKeychainMarker), options: .atomic)
    }

    /// Removes keychain passwords in the shared team keychain group whose
    /// service or account names identify this app. Items in the app's own
    /// private keychain group are handled by the shim marker on next launch.
    static func clearKeychain(bundleID: String, teamID: String, signedAppID: String) async -> Int {
        let ids = keychainIdentifiers(bundleID: bundleID, teamID: teamID, signedAppID: signedAppID)
        guard !ids.isEmpty else { return 0 }
        let classes = [kSecClassGenericPassword as String, kSecClassInternetPassword as String]
        let attrKeys = [kSecAttrService as String, kSecAttrAccount as String,
                        kSecAttrLabel as String, kSecAttrDescription as String]
        var cleared = 0
        for cls in classes {
            let query: [String: Any] = [
                kSecClass as String: cls,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll
            ]
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let raw = result else { continue }
            let items: [[String: Any]]
            if let many = raw as? [[String: Any]] { items = many }
            else if let one = raw as? [String: Any] { items = [one] }
            else { items = [] }
            for item in items {
                let haystack = attrKeys.compactMap { item[$0] as? String }.joined(separator: " ").lowercased()
                guard ids.contains(where: { haystack.contains($0) }) else { continue }
                var del: [String: Any] = [kSecClass as String: cls]
                if let group = item[kSecAttrAccessGroup as String] as? String, !group.isEmpty {
                    del[kSecAttrAccessGroup as String] = group
                }
                for key in attrKeys {
                    if let value = item[key] as? String { del[key] = value }
                }
                if SecItemDelete(del as CFDictionary) == errSecSuccess { cleared += 1 }
            }
        }
        return cleared
    }

    /// Clear cache: Library/Caches and tmp of the app and its extensions.
    /// Clear data: every file the app and its extensions saved, their app-group
    /// containers, outside caches and (when allowed) keychain passwords. The
    /// container metadata plist and the top-level folders themselves stay.
    @concurrent static func clear(_ mode: ClearMode, in container: URL, bundleID: String = "",
                                   appPath: String? = nil, teamID: String = "", signedAppID: String = "") async -> ClearResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: container.path, isDirectory: &isDir), isDir.boolValue else {
            return ClearResult(containerFound: false)
        }
        var result = ClearResult()
        let extIDs = extensionBundleIDs(forAppAt: appPath)
        let groupIDs = mode == .data ? groupIdentifiers(in: container) : []

        switch mode {
        case .cache:
            merge(clearCacheContents(of: container), into: &result)
            for ext in extIDs {
                if let c = await Self.container(for: ext) {
                    merge(clearCacheContents(of: c), into: &result)
                }
            }
        case .data:
            merge(clearAllContents(of: container), into: &result)
            for ext in extIDs {
                if let c = await Self.container(for: ext) {
                    merge(clearAllContents(of: c), into: &result)
                }
            }
            var groupDirs = cachedGroupDirs(for: bundleID)
            for gid in groupIDs {
                if let dir = groupContainer(for: gid) {
                    rememberGroupDir(dir, for: bundleID)
                    if !groupDirs.contains(dir) { groupDirs.append(dir) }
                }
            }
            for dir in groupDirs {
                merge(clearAllContents(of: dir), into: &result)
            }
            if !bundleID.isEmpty {
                let identifiers = keychainIdentifiers(bundleID: bundleID, teamID: teamID, signedAppID: signedAppID)
                _ = await clearKeychain(bundleID: bundleID, teamID: teamID, signedAppID: signedAppID)
                writeKeychainClearMarker(in: container, identifiers: identifiers)
                for ext in extIDs {
                    if let c = await Self.container(for: ext) {
                        writeKeychainClearMarker(in: c, identifiers: identifiers)
                    }
                }
            }
        }
        if !bundleID.isEmpty {
            let extra = bestEffortExternalClear(bundleID: bundleID)
            result.removed += extra.removed
            result.freed += extra.freed
        }
        return result
    }

    static func removeChildrenSync(of directory: URL) -> ClearResult {
        var result = ClearResult()
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey], options: [])) ?? []
        for url in urls {
            let freed = sizeSync(url)
            do {
                try fm.removeItem(at: url)
                result.removed += 1
                result.freed += freed
            } catch {
                result.failed += 1
                if result.firstError == nil { result.firstError = error.localizedDescription }
            }
        }
        return result
    }

    static func merge(_ other: ClearResult, into result: inout ClearResult) {
        result.removed += other.removed
        result.freed += other.freed
        result.failed += other.failed
        if result.firstError == nil { result.firstError = other.firstError }
    }

    @concurrent static func delete(_ url: URL) async -> String? {
        do {
            try FileManager.default.removeItem(at: url)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Previews

    static func image(_ url: URL, maxPixel: Int) -> AppFileImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return AppFileImage(image: UIImage(cgImage: image), width: width, height: height)
    }

    @concurrent static func thumbnail(_ url: URL, maxPixel: Int = 160) async -> UIImage? {
        image(url, maxPixel: maxPixel)?.image
    }

    static func textPreview(_ url: URL, limit: Int = 300_000) -> (text: String, truncated: Bool)? {
        if url.pathExtension.lowercased() == "plist",
           let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
           let text = String(data: xml, encoding: .utf8) {
            if text.utf8.count > limit { return (String(text.prefix(limit)) + "\n…", true) }
            return (text, false)
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: limit + 1)) ?? Data()
        if data.isEmpty { return ("", false) }
        let truncated = data.count > limit
        let slice = truncated ? data.prefix(limit) : data
        if let text = String(data: slice, encoding: .utf8) { return (text, truncated) }
        if let text = String(data: slice, encoding: .isoLatin1) { return (text, truncated) }
        return nil
    }

    @concurrent static func preview(_ entry: AppFileEntry) async -> AppFilePreviewKind {
        if entry.isImage, let info = image(entry.url, maxPixel: 2400) {
            return .image(info)
        }
        if entry.isText, let text = textPreview(entry.url) {
            return .text(text.text, truncated: text.truncated)
        }
        return .other
    }
}

// MARK: - App files overview

/// The files of one installed app: its data container and its bundle.
/// Cache and data clearing live on the app's own page.
struct AppFilesPage: View {
    let app: AppItem
    @Environment(Device.self) private var device
    @Environment(\.show) private var show
    @State private var dataURL: URL?
    @State private var dataSize: Int64?
    @State private var isLoading = true
    @State private var reloads = 0

    private var bundleURL: URL? {
        if let path = app.bundlePath, !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        if app.isInstalled, let path = app.localPath, !path.isEmpty, path.hasSuffix(".app") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 22) {
            if !device.hasDeviceAccess {
                VStack(spacing: 10) {
                    Note(icon: "access", color: Palette.steel, text: String(localized: "Start Device Access to see and clear the files in another app"))
                        .padding(.horizontal, 18)
                    Pill(title: String(localized: "Start Device Access"), icon: "access", wide: true, loud: true) {
                        show(SigningIdentityStatus.current().ready ? .verify : .signing)
                    }
                }
            }

            GroupCard(title: String(localized: "App Data")) {
                if let dataURL {
                    NavigationLink {
                        AppFolderPage(appName: app.shownName, root: dataURL, title: String(localized: "App Data"))
                    } label: {
                        let line = dataSize.map { AppFiles.sizeText($0) } ?? String(localized: "Loading…")
                        Row(icon: "folder", title: String(localized: "Browse files"), line: line) { Chevron() }
                    }
                    .buttonStyle(Pressable())
                } else if isLoading && device.hasDeviceAccess {
                    Row(icon: "folder", title: String(localized: "Looking for app data…")) { ProgressView().controlSize(.small) }
                } else {
                    let line = device.hasDeviceAccess ? String(localized: "No data folder found")
                                                      : String(localized: "Starts with Device Access")
                    Row(icon: "folder", title: String(localized: "App data"), line: line) { EmptyView() }
                }
            }

            if let bundleURL {
                GroupCard(title: String(localized: "App Bundle")) {
                    NavigationLink {
                        AppFolderPage(appName: app.shownName, root: bundleURL, title: String(localized: "App Bundle"),
                                      readOnly: true)
                    } label: {
                        Row(icon: "folder", title: String(localized: "Browse bundle"),
                            line: String(localized: "Read only")) { Chevron() }
                    }
                    .buttonStyle(Pressable())
                }
            }

        }
        .padding(.top, 8)
        .page(String(localized: "Files"))
        .task(id: reloads) { await load() }
        .onChange(of: device.verification) { _, _ in Task { await load() } }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        guard device.hasDeviceAccess else {
            dataURL = nil
            dataSize = nil
            return
        }
        let container = await AppFiles.resolve(bundleID: app.bundle)
        if let container { AppFiles.rememberContainer(container, for: app.bundle) }
        dataURL = container
        dataSize = container == nil ? nil : await AppFiles.totalSize(container!)
    }
}

// MARK: - Folder browser

struct AppFilePreview: Identifiable {
    let id = UUID()
    let entry: AppFileEntry
}

struct AppFolderPage: View {
    let appName: String
    let root: URL
    let directory: URL
    let title: String
    let readOnly: Bool
    @Environment(Device.self) private var device
    @Environment(LogStore.self) private var log
    @Environment(\.show) private var show
    @State private var entries: [AppFileEntry] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var search = ""
    @State private var preview: AppFilePreview?
    @State private var popup: Popup?
    @State private var gone: Gone?
    @State private var reloads = 0

    init(appName: String, root: URL, directory: URL? = nil, title: String? = nil, readOnly: Bool = false) {
        self.appName = appName
        self.root = root
        self.directory = directory ?? root
        self.title = title ?? directory?.lastPathComponent ?? root.lastPathComponent
        self.readOnly = readOnly
    }

    private var shownEntries: [AppFileEntry] {
        guard !search.isEmpty else { return entries }
        return entries.filter { $0.name.localizedStandardContains(search) }
    }

    private var relativePath: String {
        let rootPath = root.standardizedFileURL.path
        let path = directory.standardizedFileURL.path
        guard path != rootPath, path.hasPrefix(rootPath) else { return "" }
        return String(path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !device.hasDeviceAccess {
                VStack(spacing: 10) {
                    Note(icon: "access", color: Palette.steel, text: String(localized: "Start Device Access to see the files in another app"))
                        .padding(.horizontal, 18)
                    Pill(title: String(localized: "Start Device Access"), icon: "access", wide: true, loud: true) {
                        show(SigningIdentityStatus.current().ready ? .verify : .signing)
                    }
                }
            } else if let loadError {
                Note(icon: "warning", color: Palette.warn, text: loadError)
                    .padding(.horizontal, 18)
            } else {
                if !relativePath.isEmpty {
                    Text(relativePath).style(.line, Palette.quiet).lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 18)
                }
                if entries.count > 12 {
                    SearchBar(prompt: String(localized: "Search this folder"), text: $search)
                }
                if shownEntries.isEmpty && !isLoading {
                    let title = entries.isEmpty ? String(localized: "This folder is empty") : String(localized: "Nothing matches")
                    let text = entries.isEmpty
                        ? (readOnly ? String(localized: "Nothing to show here") : String(localized: "Nothing is saved here right now"))
                        : String(localized: "Try another name")
                    Nothing(icon: "folder", title: title, text: text).padding(.top, 30)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(shownEntries) { entry in
                            row(entry)
                        }
                    }
                    .padding(.vertical, 5)
                    .onCard()
                }
            }
        }
        .padding(.top, 8)
        .page(title)
        .task(id: reloads) { await load() }
        .onChange(of: device.verification) { _, _ in Task { await load() } }
        .toolbar {
            if device.hasDeviceAccess {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { reloads += 1 } label: { Icon("refresh") }
                        .accessibilityLabel("Reload")
                }
            }
        }
        .popup($popup)
        .undoBar(gone) { gone = nil }
        .sheet(item: $preview) { FilePreviewSheet(entry: $0.entry) }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        guard device.hasDeviceAccess else {
            entries = []
            loadError = nil
            return
        }
        let result = await AppFiles.list(directory)
        entries = result.entries
        loadError = result.error
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ entry: AppFileEntry) -> some View {
        HStack(spacing: 4) {
            Group {
                if entry.isDirectory {
                    NavigationLink {
                        AppFolderPage(appName: appName, root: root, directory: entry.url, readOnly: readOnly)
                    } label: {
                        label(entry)
                    }
                    .buttonStyle(Pressable())
                } else {
                    Button {
                        preview = AppFilePreview(entry: entry)
                    } label: {
                        label(entry)
                    }
                    .buttonStyle(Pressable())
                }
            }
            if !readOnly {
                Button {
                    askDelete(entry)
                } label: {
                    Icon("trash", size: 18).foregroundStyle(Palette.fail)
                        .frame(width: 40, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(Pressable())
                .accessibilityLabel(String(format: String(localized: "Delete %@"), entry.name))
                .padding(.trailing, 8)
            }
        }
        .contextMenu {
            if !readOnly {
                Button(role: .destructive) { askDelete(entry) } label: { Label("Delete", image: "Icons/trash") }
            }
        }
    }

    private func label(_ entry: AppFileEntry) -> some View {
        HStack(spacing: 12) {
            if entry.isImage {
                FileThumbnail(url: entry.url)
            } else if entry.isDirectory {
                Icon("folder", size: 32)
            } else {
                Image(systemName: entry.isText ? "doc.text" : "doc")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Palette.quiet)
                    .frame(width: 32, height: 32)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).style(.row).lineLimit(1).truncationMode(.middle)
                Text(entry.isDirectory ? String(localized: "Folder") : entry.sizeText).style(.line, Palette.quiet).lineLimit(1)
            }
            Spacer(minLength: 8)
            if entry.isDirectory { Chevron() }
        }
        .padding(.leading, 18)
        .padding(.trailing, readOnly ? 18 : 4)
        .padding(.vertical, 7)
        .frame(minHeight: Metrics.row)
        .contentShape(.rect)
    }

    // MARK: Deleting

    private func askDelete(_ entry: AppFileEntry) {
        popup = Popup(
            icon: "trash",
            color: Palette.fail,
            title: String(format: String(localized: "Delete %@?"), entry.name),
            text: entry.isDirectory
                ? String(localized: "This folder and everything inside it is removed permanently")
                : String(localized: "This file is removed permanently"),
            detail: entry.url.path,
            choices: [.init(title: String(localized: "Delete"), icon: "trash", look: .danger) { delete(entry) }]
        )
    }

    private func delete(_ entry: AppFileEntry) {
        Task {
            let error = await AppFiles.delete(entry.url)
            if let error {
                log.add("Couldn't delete \(entry.name): \(error)", .error)
                popup = .problem(String(format: String(localized: "Couldn't delete %@"), entry.name), error)
            } else {
                log.add("Deleted \(entry.name) from \(appName)")
                gone = Gone(text: String(format: String(localized: "%@ is deleted"), entry.name), isGood: true)
                await load()
            }
        }
    }
}

// MARK: - Thumbnails and preview

private struct FileThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.raised
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(Palette.quiet)
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .hairline(8)
        .task(id: url) {
            image = await AppFiles.thumbnail(url)
        }
    }
}

private struct FilePreviewSheet: View {
    let entry: AppFileEntry
    @Environment(\.dismiss) private var dismiss
    @State private var kind: AppFilePreviewKind?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch kind {
                    case .image(let info):
                        Image(uiImage: info.image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(.rect(cornerRadius: 18, style: .continuous))
                            .hairline(18)
                        Text(String(format: String(localized: "%lld × %lld px · %@"),
                                    info.width, info.height, entry.sizeText)).style(.line, Palette.quiet)
                    case .text(let text, let truncated):
                        VStack(alignment: .leading, spacing: 8) {
                            Text(text)
                                .font(TextStyle.mono.font)
                                .foregroundStyle(Palette.ink)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if truncated {
                                Text("Only the beginning of this file is shown").style(.line, Palette.warn)
                            }
                        }
                        .padding(16)
                        .onCard()
                    case .other:
                        Nothing(icon: "folder", title: entry.name, text: String(localized: "No preview for this kind of file"))
                            .padding(.top, 60)
                    case .none:
                        ProgressView().padding(.top, 80)
                    }
                }
                .padding(16)
            }
            .background(Palette.page, ignoresSafeAreaEdges: .all)
            .navigationTitle(entry.name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: entry.url) {
            isLoading = true
            kind = await AppFiles.preview(entry)
            isLoading = false
        }
    }
}
