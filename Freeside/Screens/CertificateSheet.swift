import SwiftUI
import UniformTypeIdentifiers

/// Everything about the certificate on one sheet: create one with an Apple ID, add a file, see the password and save a copy.
///
/// It stays the same sheet from the first tap to the end. The file picker opens on top of it and the password is typed in right here,
/// so no pop-up has to wait until another one has gone.
struct CertificateSheet: View {
    enum Start: String, Identifiable {
        case create, add, show
        var id: Self { self }
    }

    private enum Stage { case intro, signIn, create, full, pick, password, ready }
    private enum Way { case created, added, shown }

    @Environment(LogStore.self) private var log
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private let account = AppleAccount.shared
    @State private var stage: Stage
    @State private var way: Way
    @State private var popup: Popup?

    /// The ones on the Apple ID, when there is no room for another.
    @State private var others: [DeveloperCertificate] = []
    @State private var replaced: DeveloperCertificate?

    @State private var isPicking = false
    @State private var problem: SigningProblem?
    /// Picked already, and waiting for what belongs to it.
    @State private var certificate: Data?
    @State private var key: Data?
    @State private var locked: (name: String, data: Data)?
    @State private var typed = ""
    @State private var isTypedShown = false
    @State private var isOpening = false

    @State private var file: (data: Data, password: String, name: String)?
    @State private var isPasswordShown = false
    @State private var hasCopied = false
    @State private var isSaving = false
    @State private var hasSaved = false
    private let hadOne = SigningCertificate.current() != nil

    init(start: Start) {
        _stage = State(initialValue: start == .show ? .ready : start == .add ? .pick : .intro)
        _way = State(initialValue: start == .show ? .shown : start == .add ? .added : .created)
    }

    var body: some View {
        FittedSheet {
            Group {
                switch stage {
                case .intro: intro
                case .signIn: ProfileFlow(app: nil, reason: "Then Apple makes your certificate") { go(.create) }
                case .create: create
                case .full: full
                case .pick: pick
                case .password: password
                case .ready: ready
                }
            }
            .transition(.blurReplace)
        }
        .popup($popup)
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
        .onAppear { if stage == .ready { load() } }
    }

    private func go(_ next: Stage) { withAnimation(Motion.glide) { (stage, problem) = (next, nil) } }

    // MARK: Creating one

    private var intro: some View {
        VStack(spacing: 22) {
            SheetHeader(picture: .icon("key", Palette.steel), title: "Create a certificate",
                        text: account.isSignedIn ? "Apple makes it for \(account.shownName)" : "Apple makes it for your Apple ID")
            VStack(alignment: .leading, spacing: 12) {
                point("check", Palette.good, "Freeside uses it right away and you don't have to type in anything")
                point("key", Palette.steel, "You see its password after and can save a copy")
                if hadOne { point("info", Palette.warn, "It takes the place of the one you have now so save a copy of that first if you still need it") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            Note(icon: "info", color: Palette.steel,
                 text: "Freeside refreshes its own profile for the new certificate, so every app still uses that one profile.",
                 more: "If SideStore, AltStore, Zeus or another sideloader uses a different certificate, apps it signed can stop opening or updating. Use the same certificate there, or be ready to sign those apps again.")
                .softBox()
            VStack(spacing: 4) {
                Pill(title: account.isSignedIn ? "Create certificate" : "Sign in with Apple ID", icon: account.isSignedIn ? "key" : "apple", wide: true, loud: true) {
                    go(account.isSignedIn ? .create : .signIn)
                }
                QuietButton(title: "Not now") { dismiss() }
            }
        }
    }

    private func point(_ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(icon, size: 19).foregroundStyle(color).padding(.top, 1)
            Text(text).style(.line, Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var create: some View {
        RunView(plan: RunPlan(
            command: "create certificate",
            steps: [
                .init(title: "Making your key", icon: "key"),
                .init(title: "Getting the certificate", icon: "apple"),
                .init(title: "Saving it", icon: "folder"),
                .init(title: "Refreshing Freeside's profile", icon: "verified")
            ],
            finish: "Ready",
            weakStep: 1,
            running: "Creating your certificate",
            line: "This only takes a moment",
            hint: "Keep Freeside open until it's done",
            done: "Your certificate is ready",
            doneLine: "Freeside uses it from now on",
            failed: "Couldn't create the certificate",
            next: "Freeside uses it from now on",
            work: { step in
                do {
                    try await account.makeCertificate(replacing: replaced, step: step)
                } catch AppleIDError.tooManyCertificates {
                    let all = try await account.certificates()
                    guard !all.isEmpty else { throw AppleIDError.tooManyCertificates }
                    try Task.checkCancellation()
                    log.add("no room for another certificate", .warning)
                    others = all
                    go(.full)
                    // Nothing failed, it only goes on with a question.
                    throw CancellationError()
                }
            }
        ), fix: { fix in
            switch fix {
            case .signIn: go(.signIn)
            case .terms: openURL(URL(string: "https://developer.apple.com/account")!)
            default: break
            }
        }) { event in
            guard event == .next else { return }
            isPasswordShown = true
            load()
            go(.ready)
        }
    }

    /// Apple allows only a few. Which one goes is never decided here.
    private var full: some View {
        let mine = SigningCertificate.current()
        return VStack(spacing: 20) {
            SheetHeader(picture: .icon("key", Palette.steel), title: "Apple has no room for another",
                        text: "Tap the one that the new one may replace")
            ShortList(items: others, pick: askToReplace) { item in
                Row(icon: "key", title: name(of: item), line: item.content != nil && item.content == mine ? "Freeside uses it now" : item.name) { Chevron() }
            }
            .pane(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            VStack(spacing: 4) {
                Pill(title: "Use a file instead", icon: "folder", wide: true) {
                    way = .added
                    go(.pick)
                }
                QuietButton(title: "Cancel") { dismiss() }
            }
        }
    }

    private func name(of item: DeveloperCertificate) -> String { item.machine.flatMap { $0.isEmpty ? nil : $0 } ?? "Certificate" }

    private func askToReplace(_ item: DeveloperCertificate) {
        popup = Popup(
            icon: "key", title: "Replace this certificate?",
            text: "Apps signed with the one from \(name(of: item)) stop opening until you sign them again. You can't undo this",
            choices: [.init(title: "Replace it", look: .danger) {
                replaced = item
                go(.create)
            }]
        )
    }

    // MARK: Adding a file

    private var needsKey: Bool { certificate != nil && key == nil }
    private var needsCertificate: Bool { certificate == nil && key != nil }

    private var pick: some View {
        VStack(spacing: 24) {
            SheetHeader(picture: .icon("key", Palette.steel),
                        title: needsKey ? "Now add its key" : needsCertificate ? "Now add the certificate" : "Add your certificate",
                        text: problem?.title ?? (needsKey ? "The .key file that came with it" : needsCertificate ? "The .pem file that came with the key"
                            : "A .p12 file or .pem and .key together"),
                        isProblem: problem != nil)
            VStack(spacing: 4) {
                Pill(title: needsKey || needsCertificate ? "Pick the other file" : "Pick a file", icon: "folder", wide: true, loud: true) { isPicking = true }
                QuietButton(title: "Cancel") { dismiss() }
            }
        }
        .documentImporter(isPresented: $isPicking, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let places): take(places)
            case .failure: problem = .unreadable
            }
        }
    }

    private func take(_ places: [URL]) {
        problem = nil
        for place in places {
            defer { AppLibrary.removeIfTemporary(place) }
            let isOpen = place.startAccessingSecurityScopedResource()
            defer { if isOpen { place.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: place) else { return problem = .unreadable }
            let found = CertificateFile(data)
            if let p12 = found.p12 {
                locked = (place.lastPathComponent, p12)
                // Some have no password. Then nobody gets asked for one.
                return open(with: "", isTry: true)
            }
            guard found.certificate != nil || found.key != nil else { return problem = .wrongCertificateFile }
            certificate = found.certificate ?? certificate
            key = found.key ?? key
        }
        guard let certificate, let key else { return }
        guard SigningCertificate.belongs(key, to: certificate) else {
            (self.certificate, self.key) = (nil, nil)
            return problem = .wrongKey
        }
        guard let new = try? SigningCertificate.join(certificate, key) else { return problem = .wrongCertificateFile }
        save(new.data, new.password, certificate)
    }

    private var password: some View {
        VStack(spacing: 24) {
            SheetHeader(picture: .icon("key", Palette.steel), title: "Certificate password",
                        text: problem?.title ?? "You got it when you exported the file", isProblem: problem != nil)
            HStack(spacing: 8) {
                PasswordField(prompt: "Password", text: $typed, isShown: isTypedShown) { open(with: typed) }
                // Exported passwords are long and random, so it helps to see them.
                ShowButton(isShown: $isTypedShown)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 52)
            .pane(in: Capsule())
            .onChange(of: typed) { problem = nil }
            VStack(spacing: 4) {
                Pill(title: "Add certificate", wide: true, loud: true, isBusy: isOpening) { open(with: typed) }
                QuietButton(title: "Pick another file") {
                    (locked, typed) = (nil, "")
                    go(.pick)
                }
            }
        }
    }

    /// Checks the password before anything is saved.
    private func open(with password: String, isTry: Bool = false) {
        guard let locked, !isOpening else { return }
        (isOpening, problem) = (true, nil)
        Task {
            defer { isOpening = false }
            let result = await Task.detached { () -> Result<Data, SigningCertificate.Problem> in
                do throws(SigningCertificate.Problem) { return .success(try SigningCertificate.open(locked.data, password: password)) } catch { return .failure(error) }
            }.value
            switch result {
            case .success(let certificate): save(locked.data, password, certificate)
            case .failure(.wrongPassword): if isTry { go(.password) } else { problem = .wrongPassword }
            case .failure(.noKey): failPicking(.noKey)
            case .failure(.unreadable): failPicking(.wrongCertificateFile)
            }
        }
    }

    private func failPicking(_ problem: SigningProblem) {
        (locked, typed) = (nil, "")
        withAnimation(Motion.glide) { (stage, self.problem) = (.pick, problem) }
    }

    private func save(_ data: Data, _ password: String, _ certificate: Data) {
        (self.certificate, key) = (nil, nil)
        guard !SigningCertificate.hasExpired(certificate) else { return failPicking(.expired) }
        guard SigningIdentityImport.saveP12(data, password: password) else { return failPicking(.notSaved) }
        log.add("certificate added")
        load()
        go(.ready)
        // If the imported identity is for a different certificate than
        // Freeside's own profile, refresh the one default Freeside profile.
        if account.isSignedIn, !Samples.isOn {
            Task { _ = try? await account.ensureBaseProfile() }
        }
    }

    // MARK: It is there

    private func load() {
        file = SigningCertificate.copy().map { ($0.data, $0.password, SigningCertificate.name(of: $0.certificate) ?? "Certificate") }
    }

    private var ready: some View {
        VStack(spacing: 22) {
            SheetHeader(picture: .icon(way == .shown ? "key" : "verified", way == .shown ? Palette.steel : Palette.good),
                        title: way == .created ? "Your certificate is ready" : way == .added ? "Your certificate is added" : "Your certificate",
                        text: file == nil ? "It can't be opened so add it again" : "Freeside uses it by itself")
            if let file {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Name").font(.footnote).foregroundStyle(Palette.quiet)
                        Text(file.name).style(.row).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    secret(file.password)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .softBox()
                Text("You only need the password to use it in another app").font(.footnote).foregroundStyle(Palette.quiet)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                if file != nil {
                    if way != .shown { Pill(title: "Done", wide: true, loud: true) { dismiss() } }
                    Pill(title: hasSaved ? "Saved" : "Save a copy", icon: hasSaved ? "check" : "folder", wide: true, loud: way == .shown) { isSaving = true }
                } else {
                    Pill(title: "Add a file", icon: "folder", wide: true, loud: true) {
                        way = .added
                        go(.pick)
                    }
                }
                if way == .shown { QuietButton(title: "Close") { dismiss() } }
            }
        }
        .fileExporter(isPresented: $isSaving, document: file.map { CertificateDocument(data: $0.data) }, contentType: .pkcs12,
                      defaultFilename: "Freeside Certificate") { result in
            switch result {
            case .success: withAnimation(Motion.glide) { hasSaved = true }
            case .failure: popup = .problem(SigningProblem.notSaved.title, SigningProblem.notSaved.text)
            }
        }
    }

    @ViewBuilder private func secret(_ password: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Password").font(.footnote).foregroundStyle(Palette.quiet)
            if password.isEmpty { Text("It has none").style(.row) } else {
                HStack(spacing: 4) {
                    Text(isPasswordShown ? password : String(repeating: "•", count: 12))
                        .font(.body.monospaced()).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.5)
                        .textSelection(.enabled)
                        .accessibilityLabel(isPasswordShown ? password : "Hidden")
                        .contextMenu {
                            Button { copy(password) } label: { Label("Copy Password", systemImage: "doc.on.doc") }
                        }
                    Spacer(minLength: 4)
                    ShowButton(isShown: $isPasswordShown)
                    Button { copy(password) } label: {
                        Icon(hasCopied ? "check" : "copy", size: 20).foregroundStyle(hasCopied ? Palette.good : Palette.quiet).frame(width: 44, height: 44)
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel(hasCopied ? "Copied" : "Copy password")
                    .padding(.trailing, -12)
                }
            }
        }
    }

    /// Gone from the clipboard after ten minutes.
    private func copy(_ password: String) {
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: password]], options: [.expirationDate: Date.now.addingTimeInterval(600)])
        withAnimation(Motion.quick) { hasCopied = true }
    }
}

private nonisolated struct CertificateDocument: FileDocument {
    static let readableContentTypes = [UTType.pkcs12]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// The same rows in Signing and in Account. Whoever shows it also decides when the sheet opens.
struct CertificateCard: View {
    @Binding var sheet: CertificateSheet.Start?
    @State private var hasOne = Self.isThere

    /// One that came with Freeside itself is not shown, there is nothing to save.
    private static var isThere: Bool {
        ["signing.p12", "signing_key.pem"].contains { FileManager.default.fileExists(atPath: URL.documentsDirectory.appending(path: $0).path) }
            && SigningCertificate.current() != nil
    }

    var body: some View {
        GroupCard(title: "Certificate") {
            if hasOne { row("verified", "Your certificate", "See its password or save a copy", .show) }
            row("plus", hasOne ? "Create a new one" : "Create with Apple ID", "Freeside uses it right away", .create)
            row("folder", hasOne ? "Add another file" : "Add a file", "A .p12 file or .pem and .key", .add)
        }
        .disabled(ContainerRuntime.kind != nil)
        .opacity(ContainerRuntime.kind == nil ? 1 : 0.45)
        .animation(Motion.glide, value: hasOne)
        .onAppear { hasOne = Self.isThere }
        .onReceive(NotificationCenter.default.publisher(for: .signingIdentityChanged)) { _ in hasOne = Self.isThere }
        .sheet(item: $sheet) { CertificateSheet(start: $0) }
    }

    private func row(_ icon: String, _ title: String, _ line: String, _ start: CertificateSheet.Start) -> some View {
        Button { sheet = start } label: { Row(icon: icon, title: title, line: line) { Chevron() } }
            .buttonStyle(Pressable())
    }
}
