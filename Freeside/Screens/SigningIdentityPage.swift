import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Security
import Darwin

/// What Freeside currently has for signing IPAs on-device.
struct SigningIdentityStatus {
    let certificate: String
    let profile: String
    let certReady: Bool
    let profileReady: Bool
    let canRemove: Bool
    /// A profile file was picked or came along. `profileReady` is also true when an Apple ID creates them.
    var hasProfileFile: Bool

    var ready: Bool { certReady && profileReady }
    var title: String { ready ? "Ready" : "Setup Needed" }
    var color: Color { ready ? Palette.good : Palette.steel }

    /// Design preview: act as if a certificate was added.
    static var pretendsReady = ProcessInfo.processInfo.arguments.contains { $0 == "-signing-ready" || $0 == "-signing-preview" } {
        didSet { NotificationCenter.default.post(name: .signingIdentityChanged, object: nil) }
    }

    static func current() -> SigningIdentityStatus {
        if pretendsReady {
            return SigningIdentityStatus(certificate: "Added", profile: "Freeside's own",
                                         certReady: true, profileReady: true, canRemove: true, hasProfileFile: true)
        }
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let bundle = Bundle.main.bundlePath

        func has(_ dir: URL, _ name: String) -> Bool {
            fm.fileExists(atPath: dir.appendingPathComponent(name).path)
        }
        func hasBundle(_ name: String) -> Bool {
            fm.fileExists(atPath: URL(fileURLWithPath: bundle).appendingPathComponent(name).path)
        }

        let cert: String
        let certReady: Bool
        if has(docs, "signing.p12") {
            cert = "Added"; certReady = true
        } else if has(docs, "signing_cert.pem") && has(docs, "signing_key.pem") {
            cert = "Added"; certReady = true
        } else if has(docs, "signing_cert.pem") {
            cert = "Add its key too"; certReady = false
        } else if has(docs, "signing_key.pem") {
            cert = "Add the certificate too"; certReady = false
        } else if hasBundle("signing.p12") {
            cert = "Built in"; certReady = true
        } else if hasBundle("signing_cert.pem") && hasBundle("signing_key.pem") {
            cert = "Built in"; certReady = true
        } else {
            cert = "Missing"; certReady = false
        }

        var profile: String
        var profileReady: Bool
        if has(docs, "signing.mobileprovision") {
            profile = "Added"; profileReady = true
        } else if hasBundle("signing.mobileprovision") {
            profile = "Built in"; profileReady = true
        } else if hasBundle("embedded.mobileprovision") {
            profile = "Freeside's own"; profileReady = true
        } else {
            profile = "Missing"; profileReady = false
        }

        let hasFile = profileReady
        if !hasFile, AppleAccount.shared.isSignedIn { (profile, profileReady) = ("Created when needed", true) }

        let removable = ["signing.p12", "signing_cert.pem", "signing_key.pem",
                         "signing.mobileprovision", "signing_entitlements.plist",
                         "signing_p12_password"].contains { has(docs, $0) }
        return SigningIdentityStatus(certificate: cert, profile: profile,
                                     certReady: certReady, profileReady: profileReady,
                                     canRemove: removable, hasProfileFile: hasFile)
    }
}

extension Notification.Name {
    static let signingIdentityChanged = Notification.Name("freeside.signingIdentityChanged")
}

/// Certificate export callback from SideStore / AltStore:
/// freeside://certificate?cert=<base64 p12>&password=<password>
enum SigningIdentityImport {
    enum Store {
        case sideStore, altStore

        var title: String { self == .sideStore ? "SideStore" : "AltStore" }
        var scheme: String { self == .sideStore ? "sidestore" : "altstore-classic" }
    }

    static func requestURL(for store: Store) -> URL? {
        let template = "freeside://certificate?cert=$(BASE64_CERT)&password=$(PASSWORD)"
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = template.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "\(store.scheme)://certificate?callback_template=\(encoded)")
    }

    private static var docs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    /// Writes with fsync on the file and its folder (plus a global sync) so an
    /// imported signing identity survives an immediate kernel panic restart.
    @discardableResult
    static func writeSynced(_ data: Data, to url: URL) -> Bool {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return false
        }
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(getpid())")
        try? fm.removeItem(at: tmp)
        do {
            try data.write(to: tmp, options: .atomic)
        } catch {
            return false
        }
        let fd = open(tmp.path, O_RDONLY)
        if fd >= 0 {
            fsync(fd)
            close(fd)
        }
        chmod(tmp.path, 0o600)
        if rename(tmp.path, url.path) != 0 {
            try? fm.removeItem(at: url)
            if rename(tmp.path, url.path) != 0 {
                try? fm.removeItem(at: tmp)
                return false
            }
        }
        let dfd = open(dir.path, O_RDONLY)
        if dfd >= 0 {
            fsync(dfd)
            close(dfd)
        }
        sync()
        return true
    }

    @discardableResult
    static func saveP12(_ data: Data, password: String) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
        for old in ["signing_cert.pem", "signing_key.pem", "signing.p12", "signing_p12_password"] {
            try? fm.removeItem(at: docs.appendingPathComponent(old))
        }
        guard writeSynced(data, to: docs.appendingPathComponent("signing.p12")),
              writeSynced(Data(password.utf8), to: docs.appendingPathComponent("signing_p12_password")) else {
            return false
        }
        // Also sync the two PEM slots so a failed import cannot leave stale files.
        let dfd = open(docs.path, O_RDONLY)
        if dfd >= 0 { fsync(dfd); close(dfd) }
        NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
        return true
    }

    /// True for the callback SideStore and AltStore send back after exporting
    /// the certificate.
    static func isCallback(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "freeside" && url.host?.lowercased() == "certificate"
    }

    /// Handles a store callback. Nil means the certificate was saved; otherwise
    /// it is the screen-safe problem to show in Signing.
    static func handleCallback(_ url: URL) -> SigningProblem? {
        guard isCallback(url) else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .nothingCameBack
        }
        var items: [String: String] = [:]
        for item in components.queryItems ?? [] {
            items[item.name.lowercased()] = item.value ?? ""
        }
        let raw = items["cert"] ?? items["data"] ?? ""
        let password = items["password"] ?? ""
        // The store answered, but without a certificate in the callback.
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .nothingCameBack }
        let cleaned = (raw.removingPercentEncoding ?? raw).replacingOccurrences(of: " ", with: "+")
        guard let data = Data(base64Encoded: raw, options: .ignoreUnknownCharacters)
                ?? Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
              !data.isEmpty else {
            return .nothingCameBack
        }
        guard validate(data, password: password) else { return .wrongPassword }
        return saveP12(data, password: password) ? nil : .notSaved
    }

    /// Kept for callers that only need to know whether the import worked.
    @discardableResult
    static func handle(_ url: URL) -> Bool {
        handleCallback(url) == nil
    }

    /// Opens the .p12 with its password, the same check the signing engine
    /// needs, so a wrong password is caught before the file is saved.
    static func validate(_ data: Data, password: String) -> Bool {
        var items: CFArray?
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        let status = SecPKCS12Import(data as CFData, options, &items)
        guard status == errSecSuccess, let items else { return false }
        return CFArrayGetCount(items) > 0
    }
}

/// Your certificate and profile. Picking the files first, other apps second.
struct SigningIdentityPage: View {
    private struct PendingP12 {
        let name: String
        let data: Data
    }

    /// A problem handed over by the store callback, shown once the page is up.
    var startupProblem: SigningProblem?
    @State private var status = SigningIdentityStatus.current()
    /// One picker for both. With two of them on a page SwiftUI only opens the last one.
    private enum Wanted { case certificate, profile }
    @State private var wanted = Wanted.certificate
    @State private var isPicking = false
    @State private var popup: Popup?
    @State private var profiles: [SigningProfile] = []
    private enum FlowSheet: String, Identifiable {
        case signIn, createCertificate
        var id: String { rawValue }
    }
    @State private var sheet: FlowSheet?
    @State private var createAfterSignIn = false

    private var container: ContainerRuntime.Kind? { ContainerRuntime.kind }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Freeside signs apps with your own certificate. It stays on this iPhone unless you export it")
                .style(.line, Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
            Text("Add one profile for each app that needs its own App ID. Freeside picks the matching profile automatically.")
                .style(.line, Palette.faint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)

            if let container {
                Note(icon: "warning", color: Palette.warn, text: container.notice).padding(.horizontal, 18)
            }

            GroupCard {
                StatusRow(icon: "key", title: "Certificate", value: status.certificate,
                          color: status.certReady ? Palette.good : Palette.warn, sign: status.certReady ? .check : .warning)
                StatusRow(icon: "verified", title: "Profile", value: status.profile,
                          color: status.profileReady ? Palette.good : Palette.warn, sign: status.profileReady ? .check : .warning)
            }

            if profiles.count > 1 {
                GroupCard(title: "Saved profiles") {
                    ForEach(profiles) { profile in
                        Row(icon: "verified", title: profile.displayName,
                            line: profile.wildcard ? "Works for any app" : profile.appID) { EmptyView() }
                    }
                }
            }

            Group {
                GroupCard(title: status.certReady ? "Add files" : "Pick the files") {
                    choice("key", "Certificate", "A .p12 file or .pem and .key") { pick(.certificate) }
                    if !status.certReady {
                        choice("apple", "Create certificate", "With your Apple ID — free accounts work") { createCertificate() }
                    }
                    choice("verified", "Profile", "A .mobileprovision file for an app") { pick(.profile) }
                }

                GroupCard(title: "Or get it from") {
                    choice("sidestore", "SideStore") { openStore(.sideStore) }
                    choice("altstore", "AltStore") { openStore(.altStore) }
                    choice("zeus", "Zeus") { popup = zeus }
                }
            }
            .disabled(container != nil)
            .opacity(container == nil ? 1 : 0.45)

            if status.canRemove, container == nil {
                QuietButton(title: "Remove certificate", icon: "trash", color: Palette.fail) {
                    popup = Popup(
                        icon: "key", color: Palette.steel, title: "Remove your certificate?",
                        text: "Your apps stay but you can't install or update any until you add one again",
                        choices: [.init(title: "Remove", icon: "trash", look: .danger) { withAnimation(Motion.glide) { removeImported() } }]
                    )
                }
            }
        }
        .animation(Motion.glide, value: status.ready)
        .padding(.top, 4)
        .page("Signing")
        .sensoryFeedback(.success, trigger: status.ready) { _, new in new }
        .onAppear {
            status = SigningIdentityStatus.current()
            profiles = SigningProfileCatalog.profiles
        }
        .task {
            if let startupProblem { report(startupProblem) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .signingIdentityChanged)) { _ in
            status = SigningIdentityStatus.current()
            profiles = SigningProfileCatalog.profiles
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.data]) { result in
            switch wanted {
            case .certificate: handleCertificate(result)
            case .profile: handleProfile(result)
            }
        }
        .popup($popup)
        .sheet(item: $sheet, onDismiss: afterSignIn) { kind in
            switch kind {
            case .signIn:
                ProfileSheet(app: nil)
            case .createCertificate:
                CertificateCreationSheet {
                    status = SigningIdentityStatus.current()
                    profiles = SigningProfileCatalog.profiles
                }
            }
        }
    }

    private func createCertificate() {
        if AppleAccount.shared.isSignedIn {
            sheet = .createCertificate
        } else {
            createAfterSignIn = true
            sheet = .signIn
        }
    }

    private func afterSignIn() {
        guard createAfterSignIn else { return }
        createAfterSignIn = false
        guard AppleAccount.shared.isSignedIn else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            sheet = .createCertificate
        }
    }

    private func pick(_ file: Wanted) {
        wanted = file
        isPicking = true
    }

    private var zeus: Popup {
        Popup(
            icon: "zeus", title: "Get it from Zeus", text: "",
            steps: [
                "Open Zeus and tap Certificate",
                "Tap Export Certificate and copy the password it shows",
                "Come back and pick Zeus Certificate.p12 from the Zeus folder"
            ],
            choices: [
                .init(title: "Open Zeus", icon: "open") { openZeus() },
                .init(title: "Pick the file", icon: "folder", look: .second) { pick(.certificate) }
            ]
        )
    }

    /// Waits until the file picker has gone, or the pop-up would not open.
    private func show(_ popup: Popup) {
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            self.popup = popup
        }
    }

    private func report(_ problem: SigningProblem) {
        var popup = Popup.problem(problem.title, problem.text)
        // Picking the file is always the way around it.
        if case .notInstalled = problem {
            popup.choices = [.init(title: "Pick the file", icon: "folder") { pick(.certificate) }]
            popup.cancel = "Close"
        }
        show(popup)
    }

    private func askForPassword(_ file: PendingP12) {
        show(Popup(
            icon: "key", color: Palette.steel, title: "Certificate password",
            text: "You got it when you exported \(file.name). Leave it empty if there was none",
            field: .init(prompt: "Password", done: "Add certificate") { save(file, password: $0) }
        ))
    }

    private func choice(_ icon: String, _ title: String, _ line: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Row(icon: icon, title: title, line: line) { Chevron() } }
            .buttonStyle(Pressable())
    }

    private var docs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    private func openStore(_ store: SigningIdentityImport.Store) {
        guard let url = SigningIdentityImport.requestURL(for: store) else {
            report(.notInstalled(store.title))
            return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
            guard !opened else { return }
            DispatchQueue.main.async {
                report(.notInstalled(store.title))
            }
        }
    }

    private func openZeus() {
        guard let url = URL(string: "zeus://") else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            guard !opened else { return }
            DispatchQueue.main.async {
                report(.notInstalled("Zeus"))
            }
        }
    }

    private func handleCertificate(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            report(.unreadable)
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                report(.unreadable)
                return
            }
            let ext = url.pathExtension.lowercased()
            if ext == "p12" || ext == "pfx" || data.starts(with: [0x30, 0x82]) {
                askForPassword(PendingP12(name: url.lastPathComponent, data: data))
                return
            }
            guard ext == "pem" || ext == "crt" || ext == "cer" || ext == "key" else {
                report(.wrongCertificateFile)
                return
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            if text.contains("PRIVATE KEY") {
                savePEM(data, name: "signing_key.pem")
            } else if text.contains("CERTIFICATE") {
                savePEM(data, name: "signing_cert.pem")
            } else {
                report(.wrongCertificateFile)
            }
        }
    }

    private func handleProfile(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            report(.unreadable)
        case .success(let url):
            let ext = url.pathExtension.lowercased()
            guard ext == "mobileprovision" || ext == "provisionprofile" else {
                report(.wrongProfileFile)
                return
            }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                report(.unreadable)
                return
            }
            guard let info = SigningProfileCatalog.validate(data) else {
                report(.wrongProfileFile)
                return
            }
            if SigningProfileCatalog.add(data, info: info) {
                status = SigningIdentityStatus.current()
                profiles = SigningProfileCatalog.profiles
                NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
            } else {
                report(.notSaved)
            }
        }
    }

    private func savePEM(_ data: Data, name: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
        for old in ["signing.p12", "signing_p12_password"] {
            try? fm.removeItem(at: docs.appendingPathComponent(old))
        }
        if SigningIdentityImport.writeSynced(data, to: docs.appendingPathComponent(name)) {
                status = SigningIdentityStatus.current()
            NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
        } else {
            report(.notSaved)
        }
    }

    private func save(_ file: PendingP12, password: String) {
        guard SigningIdentityImport.validate(file.data, password: password) else {
            report(.wrongPassword)
            return
        }
        if !SigningIdentityImport.saveP12(file.data, password: password) {
            report(.notSaved)
            return
        }
        status = SigningIdentityStatus.current()
    }

    private func removeImported() {
        SigningIdentityStatus.pretendsReady = false
        let fm = FileManager.default
        for name in ["signing.p12", "signing_cert.pem", "signing_key.pem",
                     "signing.mobileprovision", "signing_entitlements.plist",
                     "signing_p12_password"] {
            try? fm.removeItem(at: docs.appendingPathComponent(name))
        }
        SigningProfileCatalog.removeAll()
        profiles = []
        status = SigningIdentityStatus.current()
        NotificationCenter.default.post(name: .signingIdentityChanged, object: nil)
    }
}
