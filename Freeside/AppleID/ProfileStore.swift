import Foundation

/// What a provisioning profile says about itself. The file is signed, the text in it is a plist.
nonisolated struct ProfileFile: Equatable, Sendable {
    let uuid: String
    let name: String
    /// What the App ID is called at Apple, usually the app.
    let appName: String?
    let teamID: String
    /// Without the team in front: "com.example.dune.ABCDE12345", or "*".
    let appID: String
    let devices: [String]
    let certificates: [Data]
    let expires: Date?
    let data: Data
    var path: String? = nil

    init(_ data: Data) throws {
        guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else {
            throw AppleIDError.badAnswer("profile")
        }
        let plist = try Plist.read(data[start.lowerBound..<end.upperBound], from: "profile")
        guard let uuid = plist["UUID"] as? String, let rights = plist["Entitlements"] as? [String: Any],
              let whole = rights["application-identifier"] as? String, let dot = whole.firstIndex(of: ".") else { throw AppleIDError.badAnswer("profile") }
        self.uuid = uuid
        name = plist["Name"] as? String ?? ""
        appName = plist["AppIDName"] as? String
        teamID = (plist["TeamIdentifier"] as? [String])?.first ?? String(whole[..<dot])
        appID = String(whole[whole.index(after: dot)...])
        devices = plist["ProvisionedDevices"] as? [String] ?? []
        certificates = plist["DeveloperCertificates"] as? [Data] ?? []
        expires = plist["ExpirationDate"] as? Date
        self.data = data
    }
}

/// The profiles on this iPhone: `Documents/SigningProfiles/<App ID>.mobileprovision`, one file for each App ID.
///
/// `SigningProfileCatalog` of the real app reads the same folder. It has to look again after `.signingProfilesChanged`.
nonisolated struct ProfileStore: Sendable {
    let folder: URL

    static let shared = ProfileStore(folder: URL.documentsDirectory.appending(path: "SigningProfiles", directoryHint: .isDirectory))

    /// Files that cannot be read are left out and left alone.
    func all() -> [ProfileFile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "mobileprovision" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url), var profile = try? ProfileFile(data) else { return nil }
                profile.path = url.path
                return profile
            }
    }

    /// Takes the place of an older one for the same App ID, and only once the new one is written completely.
    @discardableResult
    func save(_ data: Data) throws -> ProfileFile {
        let profile = try ProfileFile(data)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file(profile.appID), options: .atomic)
        changed()
        return profile
    }

    func remove(_ appID: String) {
        try? FileManager.default.removeItem(at: file(appID))
        changed()
    }

    private func file(_ appID: String) -> URL {
        // An App ID is letters, numbers, dots and dashes. Whatever else came along must not lead out of the folder.
        let name = String(appID.map { $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) ? $0 : "_" })
        return folder.appending(path: name.drop { $0 == "." } + ".mobileprovision")
    }

    private func changed() {
        Task { @MainActor in NotificationCenter.default.post(name: .signingProfilesChanged, object: nil) }
    }
}

extension Notification.Name {
    /// A profile was saved or removed in Documents/SigningProfiles.
    nonisolated static let signingProfilesChanged = Notification.Name("freeside.signingProfilesChanged")
}
