import SwiftUI

/// Creates a profile for one app: what it is for and what it costs, sign in, type in the code, done.
/// Whoever signed in before goes from the first part right to the last. All of it is optional and says so.
/// Without an app it is only about signing in.
struct ProfileFlow: View {
    private enum Stage { case intro, signIn, code, choose, pair, create }

    private let original: AppItem?
    /// True when there is no usable profile at all and what is missing is the
    /// one default Freeside profile, not a profile for this app.
    private let base: Bool
    /// What is waiting for it, such as "Dune installs".
    var waiting: String?
    /// What comes next, when that is something else first.
    var next: String?
    /// Goes on without a profile. Only where something is waiting for it.
    var without: (() -> Void)?
    /// Leads to Signing when the certificate is the problem.
    var openSigning: () -> Void = {}
    /// Hands over the App ID it was, once the profile is there. Empty for the app's own.
    var use: (String) -> Void = { _ in }
    var then: (() -> Void)?
    /// Without an app: what signing in is good for, and what goes on after it. Else the sheet closes.
    private var reason = "Then Freeside can create profiles for you"
    private var signedIn: (() -> Void)?

    @Environment(AppLibrary.self) private var library
    @Environment(LogStore.self) private var log
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private let account = AppleAccount.shared
    @State private var stage: Stage
    /// The App ID that was chosen. Empty for the app's own.
    @State private var chosen: String
    /// It was there before, so nothing was used up.
    @State private var isReused = false
    @State private var popup: Popup?
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var codePhase = CodeField.Phase.typing
    /// How often the code was wrong.
    @State private var misses = 0
    @State private var isShown = false
    @State private var problem: AppleAccount.Problem?
    @State private var isTexted = false
    /// The first way did not work, so a server helps.
    @State private var triesAnother = false
    @State private var work: Task<Void, Never>?
    /// Counts up when the password field should take the keyboard.
    @State private var toPassword = 0
    @FocusState private var isTypingEmail: Bool

    init(app: AppItem?, waiting: String? = nil, next: String? = nil, isSure: Bool = false, startsChoosing: Bool = false,
         without: (() -> Void)? = nil, openSigning: @escaping () -> Void = {}, use: @escaping (String) -> Void = { _ in }, then: (() -> Void)? = nil) {
        (original, self.waiting, self.next, self.without, self.openSigning, self.use, self.then) = (app, waiting, next, without, openSigning, use, then)
        // Without any usable profile, the default one-profile setup is what is
        // missing. Create/refresh Freeside's own profile for the current
        // certificate, never one profile per app.
        let makesBase = app.map { !$0.options.matchesProfileAppID } == true
            && SigningProfiles.shared.all.isEmpty
            && !SigningProfiles.shared.freesideAppID.isEmpty
        base = makesBase
        _chosen = State(initialValue: app?.options.profileAppID ?? "")
        // `isSure`: the button before said already what is going to happen. Without App IDs left it has to be said anyway.
        let account = AppleAccount.shared
        let targetID = makesBase ? SigningProfiles.shared.freesideAppID : (app.map { SigningProfiles.shared.appID(for: $0) } ?? "")
        let isStuck = app != nil && !targetID.isEmpty && account.cost(of: targetID) == .tooMuch
        // An App ID already on the Apple ID costs nothing and needs no intro.
        // Turning on Use profile App ID should go straight to fetching its profile.
        let existing = app.map { app -> Bool in
            guard account.isSignedIn, account.isKnown else { return false }
            if makesBase { return account.appIDs.contains { $0.id == targetID } }
            let own = SigningProfiles.shared.appID(for: app.bundle)
            let chosen = app.options.profileAppID
            return account.appIDs.contains { $0.id == app.bundle || $0.id == own || (!chosen.isEmpty && $0.id == chosen) }
        } ?? false
        _isReused = State(initialValue: existing)
        let needsIntro = (!isSure && !existing) || isStuck
        _stage = State(initialValue: startsChoosing ? .choose : app == nil ? .signIn : needsIntro ? .intro : !account.isSignedIn ? .signIn : Pairing.shared.isKnown ? .create : .pair)
    }

    /// Only signing in, for something that needs no profile.
    init(app: AppItem?, reason: String, signedIn: @escaping () -> Void) {
        self.init(app: app)
        (self.reason, self.signedIn) = (reason, signedIn)
    }

    /// Apple writes the iPhone into the profile, so it has to be known before.
    private var ready: Stage { Pairing.shared.isKnown ? .create : .pair }

    /// The app with the App ID that was chosen here.
    private var app: AppItem? {
        var copy = original
        copy?.options.profileAppID = chosen
        return copy
    }

    /// The app uses a profile already, so one of the App IDs is the current one.
    private var isInUse: Bool { original.map { $0.options.matchesProfileAppID && SigningProfiles.shared.match($0) != nil } ?? false }

    /// The App ID whose profile this flow makes. For the default setup it is
    /// Freeside's own App ID, not the app being installed.
    private var targetAppID: String {
        if base { return SigningProfiles.shared.freesideAppID }
        guard let app else { return "" }
        return SigningProfiles.shared.appID(for: app)
    }

    private var targetName: String {
        if base { return SigningProfiles.shared.freesideAppName }
        return app?.shownName ?? "Freeside"
    }

    /// The other App IDs on the account. Signing with one of them uses up nothing.
    private var others: [AppleAccount.AppID] {
        if base { return [] }
        guard let original else { return [] }
        let own = SigningProfiles.shared.appID(for: original.bundle)
        return account.appIDs.filter { $0.id != own }
    }

    var body: some View {
        Group {
            switch stage {
            case .intro: if let app { intro(app).transition(.blurReplace) }
            case .signIn: signIn.transition(.blurReplace)
            case .code: enterCode.transition(.blurReplace)
            case .choose: if let app { choose(app).transition(.blurReplace) }
            case .pair:
                PairingSteps(next: base ? "Then Freeside makes its profile" : app.map { L("Now %@ gets its profile", $0.shownName) }, leave: { dismiss() }) {
                    guard app != nil else { return dismiss() }
                    withAnimation(Motion.glide) { stage = .create }
                } header: { title, line, isProblem in header(title, line, isProblem) }
                    .transition(.blurReplace)
            case .create: if let app { create(app).transition(.blurReplace) }
            }
        }
        .popup($popup)
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
        .task { await account.refresh() }
        .onDisappear {
            work?.cancel()
            account.stopSigningIn()
        }
    }

    @ViewBuilder private func header(_ title: String, _ line: String) -> some View { header(title, problem?.rawValue ?? line, problem != nil) }

    @ViewBuilder private func header(_ title: String, _ line: String, _ isProblem: Bool) -> some View {
        if let app {
            // The same place as in the steps that follow, with the outline still empty.
            RunHeader(title: title, line: line, detail: stage == .choose ? app.bundle : targetAppID, isProblem: isProblem) {
                RunEmblem(art: app.shownArt, name: app.shownName, pace: .empty, state: .running)
            }
        } else {
            SheetHeader(picture: .icon("account", Palette.steel), title: title, text: line, isProblem: isProblem)
        }
    }

    // MARK: What it is, and what it costs

    private var cost: AppleAccount.Cost {
        guard app != nil else { return .none }
        return account.cost(of: targetAppID)
    }

    private func intro(_ app: AppItem) -> some View {
        let name = targetName
        let isStuck = cost == .tooMuch
        let title: String = if isStuck { "No App IDs left" }
            else if base { "One profile for every app" }
            else { L("A profile just for %@", name) }
        let line: String = if isStuck { "New ones come in a few days" }
            else if base { "Freeside's own profile is made for your current certificate" }
            else { "This is optional and you can skip it" }
        return VStack(spacing: 22) {
            header(title, line)
            VStack(alignment: .leading, spacing: 12) {
                if base {
                    if !isStuck { point("check", Palette.good, "The exploit signs every app with this one profile, so you never need one for each app") }
                    point("info", Palette.steel, "Uses Freeside's own App ID again, so it costs nothing when Apple knows it")
                } else {
                    if !isStuck { point("check", Palette.good, L("Helps when Now Playing or saved passwords don't work in %@", name)) }
                    point("info", Palette.steel, L("If %@ works fine you don't need it", name))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            AppIDCost(cost: cost)
            VStack(spacing: 4) {
                if isStuck {
                    // One that is there already is the way out.
                    if !others.isEmpty { useAnother(loud: true).padding(.bottom, 4) }
                    if let without { Pill(title: "Install without it", wide: true, loud: others.isEmpty, action: without) }
                    else if others.isEmpty { Pill(title: "OK", wide: true, loud: true) { dismiss() } }
                    if without != nil || !others.isEmpty { QuietButton(title: "Not now") { dismiss() } }
                } else {
                    Pill(title: account.isSignedIn ? (base ? "Create the Freeside profile" : L("Create profile for %@", name)) : "Sign in with Apple ID",
                         icon: account.isSignedIn ? "verified" : "apple",
                         wide: true, loud: true) { withAnimation(Motion.glide) { stage = account.isSignedIn ? ready : .signIn } }
                    if account.isSignedIn, !others.isEmpty { useAnother(loud: false).padding(.top, 4) }
                    if base { QuietButton(title: "Add a profile file instead", icon: "folder") { openSigning() } }
                    QuietButton(title: without == nil ? "Not now" : "Install without it") { if let without { without() } else { dismiss() } }
                }
            }
        }
    }

    private func useAnother(loud: Bool) -> some View {
        Pill(title: "Use one you already have", icon: "id", wide: true, loud: loud) { withAnimation(Motion.glide) { stage = .choose } }
    }

    // MARK: A new App ID or one that is there

    private func choose(_ app: AppItem) -> some View {
        let own = account.cost(of: SigningProfiles.shared.appID(for: app.bundle))
        return VStack(spacing: 20) {
            header("Choose an App ID", L("%@ installs with the one you tap", app.shownName))
            if own != .tooMuch {
                Button { pick("") } label: {
                    choice(app.shownArt, app.shownName, own == .none ? "Its own" : L("A new one for %@", app.shownName),
                           own == .none ? "You have it already" : costLine(own), isChosen: chosen.isEmpty)
                }
                .buttonStyle(Pressable())
                .pane(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            if !others.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Already on your Apple ID").font(.footnote.weight(.medium)).foregroundStyle(Palette.quiet)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 18)
                    // Five at most, the others scroll. Else the sheet would fill the whole screen.
                    ShortList(items: others, start: isInUse ? chosen : nil, pick: { pick($0.id) }) { item in
                        choice(library.art(of: item.name), item.name, item.name, item.id, isChosen: chosen == item.id)
                    }
                    .pane(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    Text("These don't use up a new one").font(.footnote).foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18)
                }
            }
            QuietButton(title: "Cancel") { dismiss() }
        }
    }

    private func choice(_ art: String?, _ name: String, _ title: String, _ line: String, isChosen: Bool) -> some View {
        AppRow(art: art, name: name, title: title, line: line) {
            if isChosen, isInUse { Icon("check", size: 20).foregroundStyle(Palette.steel) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen && isInUse ? .isSelected : [])
    }

    private func pick(_ id: String) {
        // iOS knows apps by their ID, so the one that has it now would be gone.
        if !id.isEmpty, let original, let there = library.installed(with: id, except: original) {
            popup = Popup(picture: (there.shownArt, there.shownName), title: L("Replace %@?", there.shownName),
                          text: L("It's on this iPhone with this App ID and %@ takes its place", original.shownName),
                          detail: id, choices: [.init(title: "Use it anyway") { take(id) }])
        } else { take(id) }
    }

    private func take(_ id: String) {
        chosen = id
        isReused = cost == .none
        guard let app, SigningProfiles.shared.match(app) == nil else {
            // The profile is there already, so there is nothing to wait for.
            use(id)
            if let then { then() } else { dismiss() }
            return
        }
        withAnimation(Motion.glide) { stage = ready }
    }

    private func point(_ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(icon, size: 19).foregroundStyle(color).padding(.top, 1)
            Text(LocalizedStringKey(text)).style(.line, Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Email and password

    private var signIn: some View {
        VStack(spacing: 20) {
            header("Sign in with Apple ID", triesAnother ? "Trying another way" : app.map { L("Apple creates a profile for %@", $0.shownName) } ?? reason)
            VStack(spacing: 0) {
                TextField("Email", text: $email, prompt: Text("Email").foregroundStyle(Palette.faint))
                    .style(.row)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.next)
                    .focused($isTypingEmail)
                    .onSubmit { toPassword += 1 }
                    .frame(minHeight: 52)
                HStack(spacing: 8) {
                    PasswordField(prompt: "Password", text: $password, isShown: isShown, startsTyping: false, takesOver: toPassword, submit: check)
                    ShowButton(isShown: $isShown)
                }
                .frame(minHeight: 52)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .pane(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onChange(of: email + password) { problem = nil }

            VStack(spacing: 8) {
                // With an answer nobody expected the details take that place, so there is something to go by.
                Text((problem == .unknown ? account.lastError : nil) ?? "Your password goes straight to Apple and is never saved")
                    .font(.footnote).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 2)
                Pill(title: work == nil ? "Sign in" : "Signing in", wide: true, loud: true, isBusy: work != nil, action: check)
                QuietButton(title: "Cancel") { dismiss() }
            }
        }
        .task {
            // Once the sheet is there. Any earlier and the keyboard does not come.
            try? await Task.sleep(for: .milliseconds(120))
            isTypingEmail = true
        }
    }

    private func check() {
        guard work == nil else { return }
        problem = nil
        let email = email.trimmingCharacters(in: .whitespaces)
        work = Task {
            do throws(AppleAccount.Problem) {
                let way = try await account.check(email, password) { withAnimation(Motion.glide) { triesAnother = true } }
                guard !Task.isCancelled else { return }
                (code, work, triesAnother) = ("", nil, false)
                // Apple does not always ask for a code.
                guard let way else { return goOn() }
                isTexted = way == .text
                withAnimation(Motion.glide) { stage = .code }
            } catch {
                guard !Task.isCancelled else { return }
                note()
                (problem, work, triesAnother) = (error, nil, false)
                if error == .noEmail { isTypingEmail = true } else if error == .noPassword || error == .wrongPassword { toPassword += 1 }
            }
        }
    }

    // MARK: The code

    private var enterCode: some View {
        VStack(spacing: 24) {
            header("Type in the code", isTexted ? "Apple sent you a text message" : "It shows on your Apple devices")
            CodeField(code: $code, phase: codePhase, misses: misses, submit: finish)
                .onChange(of: code) {
                    guard !code.isEmpty else { return }
                    withAnimation(Motion.glide) { (problem, codePhase) = (nil, .typing) }
                }
            VStack(spacing: 4) {
                Pill(title: isTexted ? "Send it again" : "Get a text message instead", wide: true) {
                    sendText()
                }
                QuietButton(title: "Back") {
                    work?.cancel()
                    account.stopSigningIn()
                    (work, problem, isTexted, codePhase) = (nil, nil, false, .typing)
                    withAnimation(Motion.glide) { stage = .signIn }
                }
            }
        }
    }

    private func sendText() {
        guard work == nil else { return }
        withAnimation(Motion.glide) { (isTexted, code, problem, codePhase) = (true, "", nil, .typing) }
        work = Task {
            do throws(AppleAccount.Problem) {
                try await account.sendText()
                guard !Task.isCancelled else { return }
                work = nil
            } catch {
                guard !Task.isCancelled else { return }
                note()
                withAnimation(Motion.glide) { (problem, work) = (error, nil) }
            }
        }
    }

    /// The technical side of what went wrong, only for the log.
    private func note() {
        if let text = account.lastError { log.add("Apple ID: \(text)", .error) }
    }

    /// Signed in, so on with what it was for.
    private func goOn() {
        password = ""
        guard app != nil else {
            if let signedIn { return signedIn() }
            // Everything else comes from Apple, this is the one thing that is still missing.
            if Pairing.shared.isKnown { return dismiss() }
            return withAnimation(Motion.glide) { stage = .pair }
        }
        // Only now Apple said how many are left.
        // When this app has one already it is taken. Else there is something to choose from.
        withAnimation(Motion.glide) { stage = cost == .none || others.isEmpty && cost != .tooMuch ? ready : others.isEmpty ? .intro : .choose }
    }

    private func finish() {
        guard work == nil else { return }
        codePhase = .checking
        work = Task {
            do throws(AppleAccount.Problem) {
                try await account.finish(email.trimmingCharacters(in: .whitespaces), code: code)
                guard !Task.isCancelled else { return }
                codePhase = .right
                // Long enough to see all six turn green.
                try? await Task.sleep(for: .milliseconds(750))
                guard !Task.isCancelled else { return }
                work = nil
                goOn()
            } catch {
                guard !Task.isCancelled else { return }
                note()
                misses += 1
                withAnimation(Motion.glide) { (problem, code, work, codePhase) = (error, "", nil, .wrong) }
            }
        }
    }

    // MARK: The profile

    static func count(_ number: Int) -> String { number == 0 ? L("no App IDs") : number == 1 ? L("1 App ID") : L("%lld App IDs", number) }

    private func costLine(_ cost: AppleAccount.Cost) -> String {
        if case .one(let left) = cost { L("Uses 1 of your %@", Self.count(left)) } else { "This only takes a moment" }
    }

    private func create(_ app: AppItem) -> some View {
        let name = targetName
        let step1: RunPlan.Step = if base || chosen.isEmpty {
            .init(title: L("Adding %@", name), icon: "apps")
        } else {
            .init(title: L("Using the App ID of %@", account.name(of: chosen) ?? L("another app")), icon: "id")
        }
        let doneLine: String = if base { "Every app uses it from now on" }
            else if account.hasLimit {
                isReused && account.left == 0 ? "It didn't use up a new one" : isReused ? L("You still have %@ left this week", Self.count(account.left)) : L("You have %@ left this week", Self.count(account.left))
            } else { "Freeside uses it by itself from now on" }
        return RunView(plan: RunPlan(
            art: app.shownArt,
            app: name,
            command: "create profile \(name)",
            steps: [
                .init(title: "Adding your iPhone", icon: "phone"),
                step1,
                .init(title: base ? "Refreshing Freeside's profile" : "Creating the profile", icon: "verified")
            ],
            weakStep: 1,
            running: "Creating a profile",
            line: costLine(cost),
            detail: targetAppID,
            hint: waiting.map { L("%@ right after that", $0) } ?? "Keep Freeside open until it's done",
            done: base ? "Freeside's profile is ready" : L("%@ has its profile", name),
            doneLine: doneLine,
            failed: "Couldn't create the profile",
            next: next ?? waiting.map { L("%@ now", $0) },
            work: Samples.isOn ? nil : { step in
                if base {
                    _ = try await account.ensureBaseProfile(step: step)
                } else {
                    try await SigningProfiles.shared.make(for: app, step: step)
                }
            }
        ), fix: { fix in
            switch fix {
            case .account, .signIn:
                account.signOut()
                withAnimation(Motion.glide) { stage = .signIn }
            case .terms: openURL(URL(string: "https://developer.apple.com/account")!)
            case .signing: openSigning()
            case .pair: withAnimation(Motion.glide) { stage = .pair }
            default: break
            }
        }) { event in
            switch event {
            case .done:
                if Samples.isOn, !base { SigningProfiles.shared.create(for: app) }
                use(chosen)
            case .next: then?()
            default: break
            }
        }
    }
}

/// The flow on a sheet of its own, from Install options and from Signing.
struct ProfileSheet: View {
    let app: AppItem?
    /// What it is and what it costs was said before.
    var isSure = false
    /// Goes right to the list of App IDs.
    var startsChoosing = false
    var use: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var isReady = SigningIdentityStatus.current().certReady
    @State private var isSigning = false

    var body: some View {
        FittedSheet {
            if let app, !isReady {
                VStack(spacing: 24) {
                    SheetHeader(picture: .app(art: app.shownArt, name: app.shownName), title: "Set up signing first",
                                text: "Apple needs your certificate to create a profile", detail: app.shownBundle)
                    VStack(spacing: 4) {
                        Pill(title: "Set Up Signing", icon: "key", wide: true, loud: true) { isSigning = true }
                        QuietButton(title: "Not now") { dismiss() }
                    }
                }
            } else {
                ProfileFlow(app: app, isSure: isSure, startsChoosing: startsChoosing, openSigning: { isSigning = true }, use: use)
            }
        }
        .sheet(isPresented: $isSigning, onDismiss: {
            withAnimation(Motion.glide) { isReady = SigningIdentityStatus.current().certReady }
        }) {
            NavigationStack {
                SigningIdentityPage().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { isSigning = false } }
                }
            }
            .presentationDragIndicator(.visible)
        }
    }
}

/// What creating a profile takes away, before it happens.
struct AppIDCost: View {
    let cost: AppleAccount.Cost

    var body: some View {
        switch cost {
        case .none: EmptyView()
        case .one(let left):
            VStack(spacing: 10) {
                VersionChange(old: "\(left)", new: "\(left - 1)", labels: ("App IDs now", "After this"))
                Text(L("Free accounts get %lld new App IDs every 7 days", AppleAccount.limit)).font(.footnote).foregroundStyle(Palette.quiet)
                    .multilineTextAlignment(.center)
            }
        case .unknown:
            Note(icon: "id", color: Palette.steel, text: L("Uses 1 of your %lld weekly App IDs", AppleAccount.limit), more: "An App ID already on your account costs nothing").softBox()
        case .tooMuch:
            Note(icon: "id", color: Palette.warn, text: "A new App ID needs 1 slot and you have none left", more: "Reuse an App ID already on your account or install without it").softBox()
        }
    }
}
