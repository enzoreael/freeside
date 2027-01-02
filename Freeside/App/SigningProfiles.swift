import SwiftUI

/// A provisioning profile. Every app can have its own.
struct SigningProfile: Identifiable, Hashable {
    /// What people read, the name of the app it is for.
    let name: String
    /// "com.example.dune.ABCDE12345", or "*" when it fits any app.
    let appID: String
    /// The file in Documents/SigningProfiles, when it is one on disk.
    var path: String? = nil
    var id: String { appID }
    var fitsAnyApp: Bool { appID.hasSuffix("*") }
    var wildcard: Bool { fitsAnyApp }
    var displayName: String { name }
    func matches(bundle: String) -> Bool { fitsAnyApp || appID == bundle || appID.hasPrefix(bundle + ".") }
}

/// All profiles on this iPhone, and which one belongs to an app.
///
/// Reads Documents/SigningProfiles and the profile that was picked, as `SigningProfileCatalog` of the real app does.
@Observable
final class SigningProfiles {
    static let shared = SigningProfiles()

    /// Made here with an Apple ID.
    private var made: [SigningProfile] = []
    private var removed: Set<String> = []

    /// The real ones: made with an Apple ID, and the one that was picked or came along.
    private var files: [ProfileFile] = []
    private var picked: ProfileFile?
    /// The profile Freeside itself came with, even if it belongs to an older certificate.
    private var bundled: ProfileFile?
    /// Removed ones, until Freeside is closed, so they can come back.
    @ObservationIgnored private var bin: [String: Data] = [:]

    private init() {
        guard !Samples.isOn else { return }
        refresh()
        for name in [Notification.Name.signingProfilesChanged, .signingIdentityChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SigningProfiles.shared.refresh() }
            }
        }
    }

    /// Looks into the folder again. Only takes what still works: not expired, and made for the certificate that is there now.
    func refresh() {
        let certificate = SigningCertificate.current()
        bundled = nil
        for place in [Bundle.main.bundleURL.appending(path: "embedded.mobileprovision"),
                      Bundle.main.bundleURL.appending(path: "signing.mobileprovision")] {
            if let data = try? Data(contentsOf: place), let file = try? ProfileFile(data) {
                bundled = file
                break
            }
        }
        files = ProfileStore.shared.all().filter { file in
            (file.expires ?? .distantFuture) > .now && certificate.map(file.certificates.contains) == true
        }
        let places = [URL.documentsDirectory.appending(path: "signing.mobileprovision"),
                      Bundle.main.bundleURL.appending(path: "signing.mobileprovision"), Bundle.main.bundleURL.appending(path: "embedded.mobileprovision")]
        // The profile that came with Freeside or was picked is the default
        // fallback when an app has no profile of its own. Apple ID profiles
        // created for other apps must never replace that default.
        //
        // It has to be made for the certificate Freeside signs with now.
        // Freeside's own embedded profile can belong to the certificate it was
        // installed with, which is different after the user creates a new one.
        // Signing with that pair makes iOS reject every install with
        // 0xe8008015 ("A valid provisioning profile for this executable was
        // not found"), even when the App ID matches.
        var found: ProfileFile?
        for place in places {
            guard let data = try? Data(contentsOf: place), var file = try? ProfileFile(data) else { continue }
            guard (file.expires ?? .distantFuture) > .now else { continue }
            guard let certificate, file.certificates.contains(certificate) else { continue }
            file.path = place.path
            found = file
            break
        }
        picked = found
    }

    /// The team behind the ID of an app. Empty while nobody knows it.
    var teamID: String { Samples.isOn ? MockSigningProfile.teamID : AppleAccount.shared.team?.id ?? picked?.teamID ?? files.first?.teamID ?? "" }

    /// The App ID of the profile that was picked, or empty.
    var importedID: String { Samples.isOn ? MockSigningProfile.appID : picked?.appID ?? "" }

    /// The App ID of Freeside's own (embedded) profile. It is the one profile
    /// every app uses through the app-ID bypass unless an app has its own or
    /// the user chose another one with Use profile App ID.
    var freesideAppID: String { Samples.isOn ? "com.example.freeside" : bundled?.appID ?? "" }
    var freesideAppName: String { Samples.isOn ? "Freeside" : bundled?.appName ?? "Freeside" }

    private func withTeam(_ bundle: String) -> String { teamID.isEmpty || bundle.hasSuffix(".\(teamID)") ? bundle : "\(bundle).\(teamID)" }

    private static func shown(_ file: ProfileFile) -> SigningProfile {
        SigningProfile(name: file.appID == "*" ? String(localized: "Any app") : AppleAccount.shared.name(of: file.appID) ?? file.appName ?? file.appID,
                       appID: file.appID, path: file.path)
    }

    /// Creates it at Apple and saves it in Documents/SigningProfiles.
    func make(for app: AppItem, step: @escaping @MainActor @Sendable (Int) async -> Void) async throws {
        let id = appID(for: app)
        try await AppleAccount.shared.makeProfile(for: id, name: AppleAccount.shared.name(of: id) ?? app.name, step: step)
        refresh()
    }

    var all: [SigningProfile] {
        if !Samples.isOn {
            let mine = files.map(Self.shown)
            return (picked.map { file in mine.contains { $0.appID == file.appID } ? [] : [Self.shown(file)] } ?? []) + mine
        }
        var imported: [SigningProfile] = []
        let id = MockSigningProfile.appID
        if SigningIdentityStatus.current().hasProfileFile, !made.contains(where: { $0.appID == id }) {
            imported = [SigningProfile(name: id == "*" ? String(localized: "Any app") : Sample.name(for: id), appID: id)]
        }
        return (imported + made).filter { !removed.contains($0.id) }
    }

    /// The default profile that signs any app without its own profile or a
    /// profile chosen for it: Freeside's own profile when it works with the
    /// current certificate, else any profile that does (an older imported one
    /// or a refreshed Freeside profile).
    var baseProfile: SigningProfile? {
        let all = all
        if !freesideAppID.isEmpty, let own = all.first(where: { $0.appID == freesideAppID }) {
            return own
        }
        return all.first
    }

    /// What an app is signed with right now: its own profile, else the one
    /// default profile every other app uses too.
    func current(for bundle: String) -> SigningProfile? { match(bundle) ?? baseProfile }

    /// The same order as in the real app: exactly this ID, then with the team behind it, then one for any app.
    func match(_ bundle: String) -> SigningProfile? {
        let all = all
        return all.first { $0.appID == bundle }
            ?? all.first { $0.appID == withTeam(bundle) }
            ?? all.first(where: \.fitsAnyApp)
    }

    /// The ID an app installs with when it uses its profile. The same before and after the profile exists.
    func appID(for bundle: String) -> String {
        if let match = match(bundle) { return match.fitsAnyApp ? bundle : match.appID }
        // Installed with its profile before, then the team is in there already.
        return withTeam(bundle)
    }

    /// The profile an app is signed with: the one of the App ID chosen for it, else its own.
    func match(_ app: AppItem) -> SigningProfile? {
        let chosen = app.options.profileAppID
        guard !chosen.isEmpty else { return match(app.bundle) }
        return all.first { $0.appID == chosen }
    }

    func appID(for app: AppItem) -> String {
        app.options.profileAppID.isEmpty ? appID(for: app.bundle) : app.options.profileAppID
    }

    /// Samples only.
    func create(for app: AppItem) {
        let id = appID(for: app)
        // An App ID that was there before keeps its name.
        let profile = SigningProfile(name: AppleAccount.shared.name(of: id) ?? app.name, appID: id)
        removed.remove(profile.id)
        if !made.contains(profile) { made.append(profile) }
        AppleAccount.shared.use(profile.appID, for: profile.name)
    }

    func remove(_ profile: SigningProfile) {
        guard !Samples.isOn else { return removed.formUnion([profile.id]) }
        if let file = files.first(where: { $0.appID == profile.appID }) {
            bin[profile.id] = file.data
            ProfileStore.shared.remove(profile.appID)
        } else if picked?.appID == profile.appID {
            // The one that was picked. The one inside of the app cannot go away.
            let place = URL.documentsDirectory.appending(path: "signing.mobileprovision")
            guard let data = try? Data(contentsOf: place) else { return }
            bin[profile.id] = data
            try? FileManager.default.removeItem(at: place)
            NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
        }
        refresh()
    }

    func bringBack(_ profile: SigningProfile) {
        removed.remove(profile.id)
        guard let data = bin.removeValue(forKey: profile.id) else { return }
        _ = try? ProfileStore.shared.save(data)
        refresh()
    }

    /// They only work with the certificate they were made for. The files stay: with the same certificate they are back.
    func removeAll() { (made, removed) = ([], []) }
}

extension AppItem {
    /// Has to be created before this app can install. Without any profile at all every app needs one.
    var needsProfile: Bool {
        let profiles = SigningProfiles.shared
        return profiles.all.isEmpty || (options.matchesProfileAppID && profiles.match(self) == nil)
    }
}

/// The Apple ID that creates profiles. People sign in once.
///
/// `AppleIDService` does the work, this is what the screens see. The password is never kept, the session is in the Keychain.
/// With `Samples` nothing is sent anywhere: any email works, the password "wrong" and the code 000000 show what happens when
/// something is not right.
@Observable
final class AppleAccount {
    static let shared = AppleAccount()

    @ObservationIgnored private lazy var service = AppleIDService(sources: { _, _ in [] }, trace: { text in
        Task { @MainActor in AppleAccount.shared.tell("sign in: \(text)") }
    }, report: { id, milliseconds in
        await SignInServers.shared.note(id, milliseconds)
        await AppleAccount.shared.tell("sign in: \(URL(string: id)?.host() ?? id) \(milliseconds == nil ? "did not help" : "works")")
    })
    /// Writes into the log how far a sign-in got. Set once at the start.
    @ObservationIgnored var trace: ((String) -> Void)?
    fileprivate func tell(_ text: String) { trace?(text) }
    private(set) var team: DeveloperTeam?
    /// What Apple said about the App IDs. Nil until it did.
    private var told: DeveloperAppIDs?
    /// Apple knows this iPhone already.
    private(set) var hasThisPhone = Samples.isOn
    /// The technical text of the last problem, for the log. Never has the email, the password or a code in it.
    private(set) var lastError: String?
    @ObservationIgnored private var asked = Date.distantPast

    private init() {
        guard !Samples.isOn else {
            (email, name) = (UserDefaults.standard.string(forKey: "apple-id"), UserDefaults.standard.string(forKey: "apple-name") ?? "Sam Carter")
            appIDs = Self.samples
            return
        }
        show(AppleKeychain().loadSession())
    }

    private func show(_ account: SavedAccount?) {
        (email, name, team) = (account?.session.email, account?.session.name ?? "", account?.team)
        if account == nil { (told, appIDs, hasThisPhone, asked) = (nil, [], false, .distantPast) }
    }

    private(set) var email: String?
    var isSignedIn: Bool { email != nil }

    /// Comes with the account. Empty when Apple sends none, then the email stands there.
    private(set) var name = ""
    var shownName: String { name.isEmpty ? email ?? "" : name }
    var initials: String {
        let words = (name.isEmpty ? email ?? "" : name).split(separator: " ")
        return words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
    }

    /// Apple gives a free Apple ID ten new App IDs in seven days. Paid ones have no such limit. Apple tells the numbers after
    /// signing in. "-app-ids-left 0" and "-paid YES" show the other cases.
    static let limit = 10
    /// The ones Apple knows. Another profile for one of them costs nothing.
    private(set) var appIDs: [AppID] = []
    private static var samples: [AppID] {
        let left = UserDefaults.standard.object(forKey: "app-ids-left") == nil ? 7 : UserDefaults.standard.integer(forKey: "app-ids-left")
        return ["Dune", "Folio", "Tide", "Ember", "Cove", "Slate", "Mesa", "Fern", "Halo", "Pine"].prefix(limit - left).map {
            AppID(name: $0, id: "com.example.\($0.lowercased()).\(MockSigningProfile.teamID)")
        }
    }

    struct AppID: Identifiable, Hashable {
        let name: String
        let id: String
    }

    var hasLimit: Bool { Samples.isOn ? !UserDefaults.standard.bool(forKey: "paid") : team?.isFree ?? true }
    var left: Int { told?.left ?? max(0, Self.limit - appIDs.count) }
    /// The numbers come from Apple. Offline there are none.
    var isKnown: Bool { Samples.isOn || told != nil }

    /// The app an App ID was made for.
    func name(of appID: String) -> String? { appIDs.first { $0.id == appID }?.name }

    enum Cost: Equatable { case unknown, none, one(left: Int), tooMuch }

    func cost(of appID: String) -> Cost {
        if !isSignedIn || !isKnown { return .unknown }
        if !hasLimit || appIDs.contains(where: { $0.id == appID }) { return .none }
        return left > 0 ? .one(left: left) : .tooMuch
    }

    func use(_ appID: String, for name: String) {
        if !appIDs.contains(where: { $0.id == appID }) { appIDs.append(AppID(name: name, id: appID)) }
    }

    /// Said in the line under the title, so nothing on the sheet moves. Short enough for one line.
    enum Problem: String, Error {
        case noEmail = "Type in your email first"
        case noPassword = "Type in your password first"
        case wrongPassword = "Wrong email or password"
        case wrongCode = "That code isn't right so try again"
        case paused = "Too many tries so wait a while"
        case offline = "You're offline right now"
        case noServer = "No sign-in server answers right now"
        case busy = "Apple is busy so try again in a bit"
        case tooSlow = "That took too long so try again"
        /// Something new from Apple. The details stand below the fields and in the log.
        case unknown = "Apple didn't let you in this time"
        /// The account is locked or Apple wants a new phone number.
        case website = "Sign in on account.apple.com first"
        case terms = "Sign in on developer.apple.com first"
    }

    /// Where the code goes.
    enum Way { case devices, text }

    private func problem(_ error: Error) -> Problem {
        lastError = (error as? AppleIDError)?.logText ?? "\(type(of: error))"
        return switch error as? AppleIDError {
        case .wrongPassword: .wrongPassword
        case .wrongCode: .wrongCode
        case .tooManyTries: .paused
        case .locked: .website
        case .noTeam, .terms: .terms
        case .offline: .offline
        case .noAnisette: .noServer
        case .busy: .busy
        case .tooSlow: .tooSlow
        default: .unknown
        }
    }

    /// Nil when Apple needs no code and it is done. `another` is called when the first way does not work and the next one is tried.
    func check(_ email: String, _ password: String, another: @escaping @MainActor @Sendable () -> Void) async throws(Problem) -> Way? {
        if !email.contains("@") { throw .noEmail }
        if password.isEmpty { throw .noPassword }
        guard Samples.isOn else {
            do {
                await service.use(SignInServers.shared.sources)
                switch try await service.signIn(email, password, another: { await another() }) {
                case .codeOnDevices: return .devices
                case .codeAsText: return .text
                case .done:
                    await signedIn()
                    return nil
                }
            } catch { throw problem(error) }
        }
        guard await SignInServers.shared.find(another: another) != nil else { throw .noServer }
        try? await Task.sleep(for: .milliseconds(700))
        switch password {
        case "wrong": throw .wrongPassword
        case "paused": throw .paused
        case "offline": throw .offline
        default: return .devices
        }
    }

    /// A text message instead of the code on the other devices.
    func sendText() async throws(Problem) {
        guard !Samples.isOn else { return }
        do { try await service.sendText() } catch { throw problem(error) }
    }

    /// The sheet was closed. Forgets the password.
    func stopSigningIn() {
        guard !Samples.isOn else { return }
        Task { await service.cancel() }
    }

    private func signedIn() async {
        show(await service.account)
        asked = .distantPast
        await refresh()
        NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
    }

    /// Asks Apple for the App IDs. Not more often than every half minute, unless something changed. Offline the old ones stay.
    func refresh(now: Bool = false) async {
        guard !Samples.isOn, isSignedIn, now || asked.timeIntervalSinceNow < -30 else { return }
        asked = .now
        do {
            await service.use(SignInServers.shared.sources)
            let new = try await service.appIDs()
            (told, appIDs) = (new, new.all.map { AppID(name: $0.name, id: $0.bundle) })
            if let udid = DeviceIdentity.udid() { hasThisPhone = try await service.knows(udid) }
        } catch AppleIDError.signedOut {
            show(nil)
            NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
        } catch { lastError = (error as? AppleIDError)?.logText }
    }

    func makeProfile(for appID: String, name: String, step: @escaping @MainActor @Sendable (Int) async -> Void) async throws {
        await service.use(SignInServers.shared.sources)
        try await service.makeProfile(for: appID, name: name, udid: DeviceIdentity.udid(), deviceName: UIDevice.current.name,
                                      certificate: SigningCertificate.current()) { await step($0.rawValue) }
        // The new App ID counts, and the last line says how many are left.
        await refresh(now: true)
    }

    /// Makes sure the one default profile every app can use exists for the
    /// current certificate. Normally that is Freeside's own embedded profile.
    /// After creating a new certificate, the embedded profile belongs to the
    /// old one, so this gets the same Freeside App ID again (no new App ID)
    /// with the current certificate. It does not create a profile per app.
    @discardableResult
    func ensureBaseProfile(step: @escaping @MainActor @Sendable (Int) async -> Void = { _ in }) async throws -> Bool {
        guard !Samples.isOn else { return true }
        let profiles = SigningProfiles.shared
        let id = profiles.freesideAppID
        guard !id.isEmpty else { return false }
        profiles.refresh()
        if profiles.all.contains(where: { $0.appID == id }) { return true }
        let name = self.name(of: id) ?? profiles.freesideAppName
        try await makeProfile(for: id, name: name, step: step)
        profiles.refresh()
        return profiles.all.contains(where: { $0.appID == id })
    }

    // MARK: Certificates

    /// The ones Apple has for this account.
    func certificates() async throws -> [DeveloperCertificate] {
        if Samples.isOn { return Self.sampleCertificates }
        await service.use(SignInServers.shared.sources)
        return try await forgetting { try await service.certificates() }
    }

    /// Creates one at Apple and saves it with a new password, so Freeside signs with it from then on. `old` goes away at Apple.
    func makeCertificate(replacing old: DeveloperCertificate?, step: @escaping @MainActor @Sendable (Int) async -> Void) async throws {
        await step(0)
        let request = try await Task.detached { try CertificateRequest() }.value
        await step(1)
        try Task.checkCancellation()
        // From here on it counts at Apple. Whoever closes the sheet now still gets it, or it would be lost together with its key.
        try await Task {
            let certificate: Data
            if Samples.isOn { certificate = try await sampleCertificate(request, old) } else {
                await service.use(SignInServers.shared.sources)
                certificate = try await forgetting { try await service.makeCertificate(request, replacing: old) }
            }
            await step(2)
            let file = try await Task.detached { try SigningCertificate.join(certificate, request.key) }.value
            guard SigningIdentityImport.saveP12(file.data, password: file.password) else { throw CocoaError(.fileWriteOutOfSpace) }
            tell("certificate: created")
            await step(3)
            // Keep the default one-profile setup working: the embedded profile
            // belongs to the certificate Freeside was installed with, so refresh
            // Freeside's own App ID for the new certificate. Failure here must
            // not undo the new certificate; install will offer sign-in/import.
            if !Samples.isOn {
                do {
                    if try await ensureBaseProfile() { tell("profile: refreshed for all apps") }
                } catch {
                    lastError = (error as? AppleIDError)?.logText ?? "\(error)"
                    tell("profile: refresh after certificate failed")
                }
            }
        }.value
    }

    /// When Apple ended the session the screens have to know.
    private func forgetting<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch AppleIDError.signedOut {
            show(nil)
            NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
            throw AppleIDError.signedOut
        }
    }

    private static let sampleCertificates = ["AltStore", "Sam's MacBook Pro"].map {
        DeveloperCertificate(id: $0, name: "Apple Development: Sam Carter", machine: $0, content: nil)
    }

    /// Made up, but a real one that opens. "-certificates full" shows what happens when there is no room, "none" fails.
    private func sampleCertificate(_ request: CertificateRequest, _ old: DeveloperCertificate?) async throws -> Data {
        try await Task.sleep(for: .milliseconds(900))
        switch UserDefaults.standard.string(forKey: "certificates") {
        case "full" where old == nil: throw AppleIDError.tooManyCertificates
        case "none": throw AppleIDError.busy
        default: break
        }
        #if DEBUG
        return try request.signedByItself(name: "Apple Development: \(shownName)")
        #else
        throw AppleIDError.signedOut
        #endif
    }

    func finish(_ email: String, code: String) async throws(Problem) {
        guard Samples.isOn else {
            do { try await service.finish(code: code) } catch { throw problem(error) }
            return await signedIn()
        }
        try? await Task.sleep(for: .milliseconds(900))
        if code == "000000" { throw .wrongCode }
        guard !Task.isCancelled else { return }
        self.email = email
        NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
    }

    func signOut() {
        if Samples.isOn { email = nil } else {
            show(nil)
            Task { await service.signOut() }
        }
        NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
    }
}


/// Compatibility helpers for the real app's existing screens. The real catalog is
/// `SigningProfiles.shared`, refreshed on `.signingProfilesChanged`.
enum SigningProfileCatalog {
    static var profiles: [SigningProfile] { SigningProfiles.shared.all }

    static func profile(for bundle: String) -> SigningProfile? { SigningProfiles.shared.match(bundle) }

    static func reload() { SigningProfiles.shared.refresh() }

    static func validate(_ data: Data) -> SigningProfile? {
        guard let file = try? ProfileFile(data) else { return nil }
        return SigningProfile(name: file.appName ?? file.appID, appID: file.appID, path: nil)
    }

    @discardableResult
    static func add(_ data: Data, info: SigningProfile) -> Bool {
        do {
            let file = try ProfileStore.shared.save(data)
            let docs = URL.documentsDirectory.appending(path: "signing.mobileprovision")
            try? SigningIdentityImport.writeSynced(data, to: docs)
            SigningProfiles.shared.refresh()
            return file.appID == info.appID || info.appID.isEmpty
        } catch { return false }
    }

    static func removeAll() { SigningProfiles.shared.removeAll() }
}
