import Foundation

/// Signing in and getting a profile, from the first field to the file in Documents/SigningProfiles.
///
/// The screens only talk to this. It knows nothing about them.
actor AppleIDService {
    enum Step: Int, Sendable { case device, appID, profile }

    private let web: WebSession
    private let keychain: AppleKeychain
    private let store: ProfileStore
    private let chain: AnisetteChain
    private let addresses: GrandSlam.Addresses
    private let portalAddress: URL
    private var login: GrandSlam?
    private let trace: @Sendable (String) -> Void
    /// Whether the made-up device was replaced already while somebody signs in.
    private var hasNewDevice = false
    private(set) var account: SavedAccount?

    init(sources: (WebSession, AppleKeychain) -> [any AnisetteSource], web: WebSession = WebSession(), keychain: AppleKeychain = AppleKeychain(),
         store: ProfileStore = .shared, addresses: GrandSlam.Addresses = .init(),
         portal: URL = URL(string: "https://developerservices2.apple.com/services/")!,
         trace: @escaping @Sendable (String) -> Void = { _ in }, report: @escaping @Sendable (String, Int?) async -> Void = { _, _ in }) {
        self.trace = trace
        (self.web, self.keychain, self.store, self.addresses, portalAddress) = (web, keychain, store, addresses, portal)
        chain = AnisetteChain(sources(web, keychain), report: report)
        account = keychain.loadSession()
    }

    /// The servers to ask, best one first.
    func use(_ sources: [any AnisetteSource]) async { await chain.use(sources) }

    // MARK: Signing in

    /// Nil when it is done already, which happens when Apple knows this device. `another` is called when the first way did not work.
    func signIn(_ email: String, _ password: String, another: @escaping @Sendable () async -> Void) async throws -> GrandSlam.Step {
        await login?.forget()
        // Whatever happens, the button never keeps turning for longer than this.
        return try await within(.seconds(60)) { try await self.reallySignIn(email, password, another: another) }
    }

    private func within<T: Sendable>(_ time: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: work)
            group.addTask {
                try await Task.sleep(for: time)
                throw AppleIDError.tooSlow
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func reallySignIn(_ email: String, _ password: String, another: @escaping @Sendable () async -> Void) async throws -> GrandSlam.Step {
        // Nobody should type in a password and then hear that there is no way to Apple.
        _ = try await chain.fetch(another: another)
        let chain = chain
        let login = GrandSlam(web: web, addresses: addresses, trace: trace) { try await chain.fetch() }
        self.login = login
        hasNewDevice = false
        let step = try await persist(login, email, password)
        if case .done(let session) = step { try await finish(session) }
        return step
    }

    /// Apple refuses some new devices for no reason it tells, and is too busy now and then. Three tries, not more:
    /// the same again, with a new device, and with a new device from another server. A wrong password is never sent twice.
    private func persist(_ login: GrandSlam, _ email: String, _ password: String) async throws -> GrandSlam.Step {
        for isLast in [false, false, true] {
            do {
                return try await login.signIn(email, password)
            } catch AppleIDError.busy where !isLast {
                try await Task.sleep(for: .seconds(1.5))
            } catch AppleIDError.anisetteRejected where !isLast {
                if hasNewDevice { await chain.moveOn() }
                keychain.save(AnisetteIdentity())
                hasNewDevice = true
                trace("new device, trying again")
            } catch AppleIDError.apple(let number, _) where !isLast && !hasNewDevice {
                // An answer nobody knows yet. Often it is about the device, so it gets one try with a new one.
                keychain.save(AnisetteIdentity())
                hasNewDevice = true
                trace("unknown answer \(number), trying again with a new device")
            }
        }
        throw AppleIDError.busy
    }

    func finish(code: String) async throws {
        guard let login else { throw AppleIDError.signedOut }
        try await finish(login.finish(code: code))
    }

    func sendText() async throws {
        guard let login else { throw AppleIDError.signedOut }
        try await login.sendText()
    }

    /// Closed before it was done.
    func cancel() async {
        await login?.forget()
        login = nil
    }

    func signOut() async {
        await cancel()
        account = nil
        keychain.save(SavedAccount?.none)
    }

    private func finish(_ session: AppleSession) async throws {
        let teams = try await portal(session).teams()
        // The team of the certificate counts. Without one the paid team is the better one.
        var team = teams.first { !$0.isFree } ?? teams.first
        if teams.count > 1, let certificate = SigningCertificate.current() {
            for one in teams where try await owns(certificate, portal(session), one) { team = one }
        }
        guard let team else { throw AppleIDError.noTeam }
        let new = SavedAccount(session: session, team: team)
        account = new
        keychain.save(new)
        login = nil
    }

    private func portal(_ session: AppleSession) -> DeveloperPortal {
        let chain = chain
        return DeveloperPortal(session: session, web: web, anisette: { try await chain.fetch() }, base: portalAddress)
    }

    /// Everything that needs somebody signed in. When Apple ended the session it is forgotten here, so the screens show it too.
    private func signedIn<T: Sendable>(_ work: (DeveloperPortal, DeveloperTeam) async throws -> T) async throws -> T {
        guard let account else { throw AppleIDError.signedOut }
        do {
            return try await work(portal(account.session), account.team)
        } catch AppleIDError.signedOut {
            await signOut()
            throw AppleIDError.signedOut
        }
    }

    private func owns(_ certificate: Data, _ portal: DeveloperPortal, _ team: DeveloperTeam) async throws -> Bool {
        try await portal.certificates(team).contains { $0.content == certificate }
    }

    // MARK: App IDs and profiles

    func appIDs() async throws -> DeveloperAppIDs { try await signedIn { try await $0.appIDs($1) } }

    func knows(_ udid: String) async throws -> Bool {
        try await signedIn { try await $0.devices($1).contains { $0.udid.caseInsensitiveCompare(udid) == .orderedSame } }
    }

    /// Creates the profile for one App ID and saves it. An App ID that is there already is taken and costs nothing.
    ///
    /// `certificate` is the one the app is going to be signed with. A profile without it would only fail later, while installing.
    @discardableResult
    func makeProfile(for bundle: String, name: String, udid: String?, deviceName: String, certificate: Data?,
                     step: @escaping @Sendable (Step) async -> Void = { _ in }) async throws -> ProfileFile {
        try await signedIn { portal, team in
            guard let certificate else { throw AppleIDError.noCertificate }
            guard let udid, DeviceIdentity.isValid(udid) else { throw AppleIDError.noDeviceID }
            await step(.device)
            guard try await self.owns(certificate, portal, team) else { throw AppleIDError.otherAppleID }
            if try await !portal.devices(team).contains(where: { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }) {
                try await portal.add(DeveloperDevice(udid: udid, name: deviceName), to: team)
            }
            await step(.appID)
            let known = try await portal.appIDs(team).all.first { $0.bundle.caseInsensitiveCompare(bundle) == .orderedSame }
            let app = if let known { known } else { try await portal.addAppID(bundle, name: name, to: team) }
            await step(.profile)
            let data = try await portal.profile(app, team)
            let profile = try ProfileFile(data)
            // Better to know it now than to have iOS refuse the app.
            guard profile.certificates.contains(certificate) else { throw AppleIDError.otherAppleID }
            guard profile.devices.contains(where: { $0.caseInsensitiveCompare(udid) == .orderedSame }) else { throw AppleIDError.badDevice }
            try Task.checkCancellation()
            return try self.store.save(data)
        }
    }

    /// For whoever has no certificate yet. It never revokes another one.
    func makeCertificate(machine: String = "Freeside", in folder: URL = .documentsDirectory,
                         step: @escaping @Sendable (Int) async -> Void = { _ in }) async throws -> Data {
        try await signedIn { portal, team in
            await step(0)
            let request = try CertificateRequest()
            await step(1)
            let new = try await portal.add(request, machine: machine, to: team)
            guard let content = new.content else { throw AppleIDError.badAnswer("apple certificates") }
            await step(2)
            try SigningCertificate.save(content, request, in: folder)
            return content
        }
    }
}
