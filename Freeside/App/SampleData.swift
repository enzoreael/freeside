import SwiftUI
import UIKit

/// What to change before an app is signed and installed. Empty text keeps what
/// the app came with.
struct InstallOptions: Hashable, Codable {
    var name = ""
    var bundle = ""
    var version = ""
    /// File name of a custom icon in Application Support/Freeside/CustomIcons.
    var icon = ""
    /// File names inside Documents/Tweaks (.dylib or .deb).
    var tweaks: [String] = []
    var removesExtensions = false
    var removesWatchApps = false
    var sharesFiles = false
    var allowsOlder = false
    var removesSupportedDevices = false
    /// Signs the app under its provisioning profile's explicit App ID by
    /// setting its Bundle ID to match. Off by default.
    var matchesProfileAppID = false
    /// An App ID that is on the Apple ID already, chosen instead of a new one for this app. Empty for its own.
    var profileAppID = ""
    /// Makes the app see the real App ID (team + Bundle ID) inside the app.
    var spoofsAppID = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case name, bundle, version, icon, tweaks
        case removesExtensions, removesWatchApps, sharesFiles, allowsOlder, removesSupportedDevices
        case matchesProfileAppID, profileAppID, spoofsAppID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        bundle = try c.decodeIfPresent(String.self, forKey: .bundle) ?? ""
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? ""
        tweaks = try c.decodeIfPresent([String].self, forKey: .tweaks) ?? []
        removesExtensions = try c.decodeIfPresent(Bool.self, forKey: .removesExtensions) ?? false
        removesWatchApps = try c.decodeIfPresent(Bool.self, forKey: .removesWatchApps) ?? false
        sharesFiles = try c.decodeIfPresent(Bool.self, forKey: .sharesFiles) ?? false
        allowsOlder = try c.decodeIfPresent(Bool.self, forKey: .allowsOlder) ?? false
        removesSupportedDevices = try c.decodeIfPresent(Bool.self, forKey: .removesSupportedDevices) ?? false
        matchesProfileAppID = try c.decodeIfPresent(Bool.self, forKey: .matchesProfileAppID) ?? false
        profileAppID = try c.decodeIfPresent(String.self, forKey: .profileAppID) ?? ""
        spoofsAppID = try c.decodeIfPresent(Bool.self, forKey: .spoofsAppID) ?? false
    }

    /// A profile App ID is usable for this app when it is the app's Bundle ID
    /// or its free-team suffix form (bundle + ".TEAMID").
    static func profileMatches(bundle: String, profileID: String) -> Bool {
        guard !bundle.isEmpty, !profileID.isEmpty else { return false }
        return profileID == bundle || profileID.hasPrefix(bundle + ".")
    }

    var isChanged: Bool { self != InstallOptions() }

    var summary: String {
        let plain = InstallOptions()
        let changes = [
            name != plain.name, bundle != plain.bundle, version != plain.version,
            !icon.isEmpty, removesExtensions, removesWatchApps, sharesFiles,
            allowsOlder, removesSupportedDevices, matchesProfileAppID, spoofsAppID
        ].count { $0 } + tweaks.count
        return changes == 0
            ? String(localized: "Unchanged")
            : changes == 1 ? String(localized: "1 change") : String(format: String(localized: "%ld changes"), changes)
    }

    /// Names of the options that differ from a plain install, for update and
    /// install messages.
    var settingNames: [String] {
        var names: [String] = []
        if !name.isEmpty { names.append(String(localized: "Name")) }
        if !bundle.isEmpty { names.append("Bundle ID") }
        if !version.isEmpty { names.append(String(localized: "Version")) }
        if !icon.isEmpty { names.append(String(localized: "Custom icon")) }
        if matchesProfileAppID { names.append(String(localized: "Use profile App ID")) }
        if !profileAppID.isEmpty { names.append(String(localized: "Another App ID")) }
        if spoofsAppID { names.append(String(localized: "Spoof App ID")) }
        if removesExtensions { names.append(String(localized: "Remove extensions")) }
        if removesWatchApps { names.append(String(localized: "Remove Watch app")) }
        if sharesFiles { names.append(String(localized: "Show in Files")) }
        if allowsOlder { names.append(String(localized: "Allow older iOS")) }
        if removesSupportedDevices { names.append(String(localized: "Allow any device")) }
        if !tweaks.isEmpty {
            names.append(tweaks.count == 1
                         ? String(localized: "1 tweak")
                         : String(format: String(localized: "%ld tweaks"), tweaks.count))
        }
        return names
    }

    var settingSummary: String { settingNames.formatted(.list(type: .and)) }

    /// Absolute path of the chosen icon, when it still exists.
    nonisolated var iconPath: String? {
        guard !icon.isEmpty else { return nil }
        let url = Self.customIconDirectory.appendingPathComponent(icon)
        return FileManager.default.fileExists(atPath: url.path) ? url.path : nil
    }

    nonisolated static var customIconDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Freeside/CustomIcons", isDirectory: true)
    }

    /// Icons extracted from IPA files. Stored in the current app container and
    /// referred to by name, never by an absolute path that changes on update.
    nonisolated static let extractedIconPrefix = "freeside-icon:"

    nonisolated static var iconDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Freeside/Icons", isDirectory: true)
    }

    /// The file for an extracted icon, if it is still in this container.
    nonisolated static func extractedIconURL(named name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("..") else { return nil }
        let url = iconDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Turns chosen image data into a square 1024 PNG and returns its file name.
    static func saveIcon(from data: Data) -> String? {
        guard let image = UIImage(data: data) else { return nil }
        return saveIcon(image)
    }

    /// Turns a chosen image file into a square 1024 PNG and returns its file name.
    static func saveIcon(from url: URL) -> String? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return saveIcon(from: data)
    }

    private static func saveIcon(_ image: UIImage) -> String? {
        let side: CGFloat = 1024
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let square = renderer.image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let size = image.size
            guard size.width > 0, size.height > 0 else { return }
            // Aspect fill, centered.
            let scale = max(side / size.width, side / size.height)
            let width = size.width * scale
            let height = size.height * scale
            image.draw(in: CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height))
        }
        guard let png = square.pngData() else { return nil }
        let dir = customIconDirectory
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = "icon-\(UUID().uuidString.prefix(8)).png"
            try png.write(to: dir.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func deleteIcon(named name: String) {
        guard !name.isEmpty else { return }
        try? FileManager.default.removeItem(at: customIconDirectory.appendingPathComponent(name))
    }
}

/// A tweak, extension or framework found in an IPA.
struct AppPart: Hashable, Codable {
    var name: String
    var kind: String

    var icon: String {
        switch kind {
        case "Tweak": "tweak"
        case "Extension": "extension"
        default: "frameworks"
        }
    }
}

/// One app: installed on the phone, saved in the library, or listed by a source.
struct AppItem: Identifiable, Hashable, Codable {
    var id: String { bundle.isEmpty ? (localPath ?? name) : bundle }
    var name: String
    var bundle: String
    var art: String?
    var version: String
    var update: String?
    var size: String?
    /// The oldest iOS version the app says it runs on.
    var minimum: String?
    /// CFBundleVersion, when the IPA or installed bundle has one.
    var build: String = ""
    /// Signing team and embedded provisioning profile details for installed apps.
    var teamID: String = ""
    var profileName: String = ""
    var profileUUID: String = ""
    var profileExpiry: String = ""
    var installed: Bool = false
    /// Any app with an embedded provisioning profile (not from the App Store).
    var sideloaded = false
    /// True when Freeside itself signed and installed this app.
    var freesideInstalled = false
    /// True when the installed copy was signed by another team or came from the App Store.
    var isFromElsewhere = false
    /// The application-identifier iOS reads from the installed code signature.
    /// Empty for library entries and apps that aren't sideloaded.
    var signedAppID: String = ""
    /// True while the app only works with device access running. Never true for a sideloaded app.
    var needsAccess = false
    /// Remote address of an IPA from a source.
    var download: String?
    /// Local IPA path, when chosen from Files or downloaded.
    var localPath: String?
    /// Installed bundle this install replaces under a new Bundle ID. Not saved.
    var replacesBundle: String?
    /// Installed bundle path, when listed from the device.
    var bundlePath: String?
    /// When the IPA was added to the library.
    var added: String?
    /// Tweaks, extensions and frameworks found in the IPA.
    var contents: [AppPart] = []
    /// What the new version changes.
    var news: String?
    /// What the app's page tells about it. From its source, else from a source that knows the bundle ID.
    var tagline: String?
    var about: String?
    var developer: String?
    var shots: [String] = []
    var released: String?
    var options = InstallOptions()
    /// The options the copy on the phone was installed with. When they differ from `options`, nothing has happened yet.
    var installedOptions = InstallOptions()
    /// The bundle ID the copy on the phone has, when it is not the original.
    var installedBundle: String?

    /// Install options only make sense with an IPA. App Store apps have none, and Freeside does not change itself.
    /// An installed app Freeside did not install can also have no IPA to change, so it stays out.
    var canBeChanged: Bool { !isFreeside && (!isInstalled || freesideInstalled) }
    var hasOpenChanges: Bool { isInstalled && options != installedOptions }
    /// The tweak is really in the copy on the phone, not only chosen for the next install.
    func hasInstalled(_ tweak: String) -> Bool { isInstalled && installedOptions.tweaks.contains(tweak) }
    /// Another bundle ID means a second app next to the one that is there.
    var becomesSecondApp: Bool { isInstalled && shownBundle != (installedBundle ?? bundle) }

    var shownName: String { options.name.isEmpty ? name : options.name }
    var shownBundle: String {
        if options.matchesProfileAppID {
            if !options.profileAppID.isEmpty { return options.profileAppID }
            let profileID = SigningProfiles.shared.appID(for: bundle)
            if !profileID.isEmpty { return profileID }
        }
        return options.bundle.isEmpty ? bundle : options.bundle
    }
    var shownVersion: String { options.version.isEmpty ? version : options.version }
    /// The picture to show: the custom icon chosen in Install options, else the app's own.
    var shownArt: String? { options.iconPath ?? art }
    /// The file name shown when the bundle ID is not known yet.
    var fileName: String { localPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? name }
    var isInstalled: Bool { installed }
    var job: Job { !installed ? .install : update != nil ? .update : .refresh }
    /// True for the Freeside app the user is running.
    var isFreeside: Bool { !bundle.isEmpty && bundle == Bundle.main.bundleIdentifier }

    private enum CodingKeys: String, CodingKey {
        case name, bundle, art, version, update, size, minimum, build, teamID, profileName, profileUUID, profileExpiry
        case installed, sideloaded, freesideInstalled, isFromElsewhere, signedAppID, needsAccess
        case download, localPath, bundlePath, added, contents, news, tagline, about, developer, shots, released, options
        case installedOptions, installedBundle
    }

    init(name: String, bundle: String, art: String?, version: String, update: String? = nil,
         size: String?, minimum: String? = nil, build: String = "", teamID: String = "",
         profileName: String = "", profileUUID: String = "", profileExpiry: String = "",
         installed: Bool = false, sideloaded: Bool = false,
         freesideInstalled: Bool = false, isFromElsewhere: Bool = false, signedAppID: String = "", needsAccess: Bool = false, download: String? = nil, localPath: String? = nil,
         bundlePath: String? = nil, added: String? = nil, contents: [AppPart] = [], news: String? = nil,
         tagline: String? = nil, about: String? = nil, developer: String? = nil, shots: [String] = [],
         released: String? = nil, options: InstallOptions = InstallOptions(),
         installedOptions: InstallOptions = InstallOptions(), installedBundle: String? = nil) {
        self.name = name
        self.bundle = bundle
        self.art = art
        self.version = version
        self.update = update
        self.size = size
        self.minimum = minimum
        self.build = build
        self.teamID = teamID
        self.profileName = profileName
        self.profileUUID = profileUUID
        self.profileExpiry = profileExpiry
        self.installed = installed
        self.sideloaded = sideloaded
        self.freesideInstalled = freesideInstalled
        self.isFromElsewhere = isFromElsewhere
        self.signedAppID = signedAppID
        self.needsAccess = needsAccess
        self.download = download
        self.localPath = localPath
        self.bundlePath = bundlePath
        self.added = added
        self.contents = contents
        self.news = news
        self.tagline = tagline
        self.about = about
        self.developer = developer
        self.shots = shots
        self.released = released
        self.options = options
        self.installedOptions = installedOptions
        self.installedBundle = installedBundle
    }

    /// Tolerant decoding so library entries saved by older builds still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        bundle = try c.decodeIfPresent(String.self, forKey: .bundle) ?? ""
        art = try c.decodeIfPresent(String.self, forKey: .art)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        update = try c.decodeIfPresent(String.self, forKey: .update)
        size = try c.decodeIfPresent(String.self, forKey: .size)
        minimum = try c.decodeIfPresent(String.self, forKey: .minimum)
        build = try c.decodeIfPresent(String.self, forKey: .build) ?? ""
        teamID = try c.decodeIfPresent(String.self, forKey: .teamID) ?? ""
        profileName = try c.decodeIfPresent(String.self, forKey: .profileName) ?? ""
        profileUUID = try c.decodeIfPresent(String.self, forKey: .profileUUID) ?? ""
        profileExpiry = try c.decodeIfPresent(String.self, forKey: .profileExpiry) ?? ""
        installed = try c.decodeIfPresent(Bool.self, forKey: .installed) ?? false
        sideloaded = try c.decodeIfPresent(Bool.self, forKey: .sideloaded) ?? false
        freesideInstalled = try c.decodeIfPresent(Bool.self, forKey: .freesideInstalled) ?? false
        isFromElsewhere = try c.decodeIfPresent(Bool.self, forKey: .isFromElsewhere) ?? false
        signedAppID = try c.decodeIfPresent(String.self, forKey: .signedAppID) ?? ""
        needsAccess = try c.decodeIfPresent(Bool.self, forKey: .needsAccess) ?? false
        download = try c.decodeIfPresent(String.self, forKey: .download)
        localPath = try c.decodeIfPresent(String.self, forKey: .localPath)
        bundlePath = try c.decodeIfPresent(String.self, forKey: .bundlePath)
        added = try c.decodeIfPresent(String.self, forKey: .added)
        contents = try c.decodeIfPresent([AppPart].self, forKey: .contents) ?? []
        news = try c.decodeIfPresent(String.self, forKey: .news)
        tagline = try c.decodeIfPresent(String.self, forKey: .tagline)
        about = try c.decodeIfPresent(String.self, forKey: .about)
        developer = try c.decodeIfPresent(String.self, forKey: .developer)
        shots = try c.decodeIfPresent([String].self, forKey: .shots) ?? []
        released = try c.decodeIfPresent(String.self, forKey: .released)
        options = try c.decodeIfPresent(InstallOptions.self, forKey: .options) ?? InstallOptions()
        installedOptions = try c.decodeIfPresent(InstallOptions.self, forKey: .installedOptions) ?? InstallOptions()
        installedBundle = try c.decodeIfPresent(String.self, forKey: .installedBundle)
    }
}

extension AppItem {
    /// The App ID without the team prefix, as iOS uses it in system lookups.
    var signedAppIDShort: String {
        guard !signedAppID.isEmpty else { return "" }
        guard let dot = signedAppID.firstIndex(of: ".") else { return signedAppID }
        return String(signedAppID[signedAppID.index(after: dot)...])
    }

    /// True when an installed app's Bundle ID differs from its signed App ID.
    var signedAppIDMismatch: Bool {
        isInstalled && !signedAppID.isEmpty && !bundle.isEmpty && signedAppIDShort != bundle
    }
}

extension AppItem {
    /// Explains what installing this IPA does when the same Bundle ID is
    /// already installed on the phone.
    func installEffect(against existing: AppItem) -> String {
        let name = existing.shownName
        let from = existing.version.isEmpty ? String(localized: "the installed version") : existing.version
        let to = shownVersion.isEmpty ? String(localized: "this IPA") : shownVersion
        if AppLibrary.isNewer(shownVersion, than: existing.version) {
            if existing.freesideInstalled {
                return String(format: String(localized: "Installing will update %@ from %@ to %@ and keep its data."),
                              name, from, to)
            }
            return String(format: String(localized: "This Bundle ID is already installed as %@. Freeside will update it from %@ to %@ in its place and keep its data."),
                          name, from, to)
        }
        if existing.freesideInstalled {
            return String(format: String(localized: "This matches %@ already installed on this iPhone. Installing will replace version %@ with %@."),
                          name, from, to)
        }
        return String(format: String(localized: "This Bundle ID is already installed as %@. Freeside will replace it with %@ in its place and keep its data."),
                      name, to)
    }
}

extension AppItem {
    init(_ app: SourceApp) {
        self.init(
            name: app.name,
            bundle: app.id,
            art: app.art,
            version: app.version ?? "",
            size: app.size,
            minimum: app.minimum,
            installed: false,
            download: app.download,
            news: app.news,
            tagline: app.tagline,
            about: app.about,
            developer: app.developer,
            shots: app.shots ?? [],
            released: app.date
        )
    }
}

enum Job: String, Hashable, Codable {
    case install = "Install", update = "Update", refresh = "Refresh"

    /// The action word in a sentence, in the language it is shown in.
    var verb: String {
        switch self {
        case .install: String(localized: "install")
        case .update: String(localized: "update")
        case .refresh: String(localized: "refresh")
        }
    }

    var doing: String {
        switch self {
        case .install: String(localized: "Installing")
        case .update: String(localized: "Updating")
        case .refresh: String(localized: "Refreshing")
        }
    }
}

/// Preview-only content. The running app uses real data from the device and from sources.
enum Sample {
    /// Start with the launch argument "-empty YES" to see the app before anything is in it.
    static let isEmpty = UserDefaults.standard.bool(forKey: "empty")

    static let profiles = ["Freeside", "Development", "Ad Hoc"]
    static let tweaks = ["RoundIcons.dylib", "Haptics.dylib", "DarkMode.deb"]

    static let freeside = app("Freeside", "1.0.0", "12 MB") {
        $0.bundle = Bundle.main.bundleIdentifier ?? "com.example.freeside"
        ($0.installed, $0.sideloaded) = (true, true)
    }
    static let apps = isEmpty ? [] : [
        freeside,
        app("Ridge", "3.2", "48 MB") {
            ($0.tagline, $0.developer) = ("Trail maps for the mountains", "Example Studio")
            $0.about = "Find a trail near you and follow it even without signal. Ridge saves the map to your iPhone before you go and records where you walked.\n\nShare a route with friends or bring one in from a GPX file"
            ($0.installed, $0.sideloaded, $0.freesideInstalled) = (true, true, true)
            ($0.update, $0.news) = ("3.3", "Faster maps and a fix for the crash when you open a saved route")
            $0.build = "320"
            $0.signedAppID = "ABCDE12345.com.example.ridge"
            $0.teamID = "ABCDE12345"
            $0.profileName = "iOS Team Provisioning Profile: com.example.ridge"
            $0.profileExpiry = "2027-01-05"
        },
        app("Tide", "1.8", "96 MB") { ($0.installed, $0.needsAccess) = (true, true) },
        app("Haze", "2.1", "40 MB") {
            ($0.installed, $0.sideloaded) = (true, true)
            $0.build = "210"
            ($0.update, $0.news) = ("2.2", "Clouds now move with the wind and the widget is back")
            $0.signedAppID = "ZZZZZZZZZZ.com.example.haze"
            $0.teamID = "ZZZZZZZZZZ"
            $0.profileName = "iOS Team Provisioning Profile: com.example.haze"
            $0.profileExpiry = "2027-02-01"
        },
        app("Dune", "2.4.1", "64 MB") {
            ($0.tagline, $0.developer) = ("A quiet place to write", "Example Studio")
            $0.about = "One page and nothing else around it. Everything you write is saved as you go and stays on your iPhone"
            $0.build = "241"
            $0.contents = [
                AppPart(name: "DuneCore.dylib", kind: "Tweak"),
                AppPart(name: "DuneWidget", kind: "Extension"),
                AppPart(name: "Frameworks", kind: "6")
            ]
        },
        app("Folio", "2.0", "77 MB") { $0.contents = [AppPart(name: "Frameworks", kind: "3")] },
    ] + many

    /// Start with "-many YES" for a phone as full as a real one.
    private static let many: [AppItem] = !UserDefaults.standard.bool(forKey: "many") ? [] : (1...120).map { number in
        app("App \(number)", "1.\(number)", "\(number) MB") {
            ($0.art, $0.installed, $0.sideloaded) = (nil, true, true)
            $0.freesideInstalled = number.isMultiple(of: 3)
        }
    }

    /// What the file picker shows in the design previews.
    static let files = [
        app("Ribbon", "5.0", "31 MB") { $0.contents = [AppPart(name: "RibbonShare", kind: "Extension")] },
        app("Basalt", "0.9", "22 MB"),
        // An IPA whose icon could not be read.
        app("Quill", "1.2", "18 MB") { $0.art = nil },
        // A newer one of an app that is installed.
        app("Ridge", "3.3", "49 MB")
    ]

    private static func app(_ name: String, _ version: String, _ size: String, _ more: (inout AppItem) -> Void = { _ in }) -> AppItem {
        var app = AppItem(
            name: name, bundle: "com.example.\(name.lowercased())", art: "asset:\(name.lowercased())", version: version, size: size
        )
        (app.minimum, app.added, app.released) = ("17.0", "Today", "2026-12-20")
        more(&app)
        return app
    }

    private static let lines: [(String, LogLine.Level, String)] = [
        ("09:38:10", .command, "$ start"),
        ("09:38:10", .debug, "checking device"),
        ("09:38:11", .info, "iPhone 17 Pro on iOS 27.0.1"),
        ("09:38:12", .debug, "starting service"),
        ("09:38:14", .debug, "applying settings"),
        ("09:38:15", .info, "ready"),
        ("09:40:02", .command, "$ install Dune"),
        ("09:40:03", .debug, "preparing"),
        ("09:40:05", .debug, "signing Dune 2.4.1"),
        ("09:40:09", .info, "installed Dune"),
        ("09:40:10", .debug, "signing Ribbon 5.0"),
        ("09:40:40", .warning, "request timed out so trying again"),
        ("09:40:55", .error, "failed because there is no internet"),
        ("09:41:02", .debug, "signing Basalt 0.9"),
        ("09:41:14", .info, "installed Basalt"),
        ("10:05:31", .warning, "device restarted"),
        ("10:05:32", .warning, "device access needs to start again"),
    ]
    static let log = isEmpty ? [] : lines.map { LogLine(time: $0.0, level: $0.1, message: $0.2) }
}
