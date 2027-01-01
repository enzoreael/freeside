import Foundation

/// The UDID of this iPhone. A profile only works on the devices that are written into it, and iOS tells no app its own UDID.
nonisolated enum DeviceIdentity {
    /// The real app can put it here as soon as device access knows it. Asked first.
    @MainActor static var known: (() -> String?)?

    @MainActor static func udid() -> String? {
        #if DEBUG
        if let test = UserDefaults.standard.string(forKey: "udid") { return test }
        #endif
        return known?() ?? fromPairingFile() ?? fromOwnProfile()
    }

    /// Pairing files have it inside. Any of them in Documents will do, whatever it is called.
    private static func fromPairingFile() -> String? {
        let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for file in files where ["plist", "mobiledevicepairing", "mobiledevicepair"].contains(file.pathExtension.lowercased()) {
            guard (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max < 200_000, let data = try? Data(contentsOf: file),
                  let plist = try? Plist.read(data, from: "pairing file"), let udid = plist["UDID"] as? String, isValid(udid) else { continue }
            return udid
        }
        return nil
    }

    /// The profile Freeside was signed with. Only when there is a single device in it, with more nobody knows which one this is.
    private static func fromOwnProfile() -> String? {
        guard let file = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let data = try? Data(contentsOf: file),
              let profile = try? ProfileFile(data), profile.devices.count == 1, isValid(profile.devices[0]) else { return nil }
        return profile.devices[0]
    }

    /// "00008130-001A2B3C4D5E6F70" or forty characters on older ones.
    static func isValid(_ udid: String) -> Bool { udid.wholeMatch(of: /[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9A-Fa-f]{40}/) != nil }
}
