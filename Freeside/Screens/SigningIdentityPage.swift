import SwiftUI
import UIKit
import UniformTypeIdentifiers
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
    var title: String { ready ? String(localized: "Ready") : String(localized: "Setup Needed") }
    var color: Color { ready ? Palette.good : Palette.steel }

    /// Design preview: act as if a certificate was added.
    static var pretendsReady = ProcessInfo.processInfo.arguments.contains { $0 == "-signing-ready" || $0 == "-signing-preview" } {
        didSet { NotificationCenter.default.post(name: .signingIdentityChanged, object: nil) }
    }

    static func current() -> SigningIdentityStatus {
        if pretendsReady {
            return SigningIdentityStatus(certificate: String(localized: "Added"), profile: String(localized: "Freeside's own"),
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
            // A wrong password shows here and not only while installing.
            certReady = SigningCertificate.current() != nil
            cert = certReady ? String(localized: "Added") : String(localized: "Add it again")
        } else if has(docs, "signing_cert.pem") && has(docs, "signing_key.pem") {
            cert = String(localized: "Added"); certReady = true
        } else if has(docs, "signing_cert.pem") {
            cert = String(localized: "Add its key too"); certReady = false
        } else if has(docs, "signing_key.pem") {
            cert = String(localized: "Add the certificate too"); certReady = false
        } else if hasBundle("signing.p12") {
            cert = String(localized: "Built in"); certReady = true
        } else if hasBundle("signing_cert.pem") && hasBundle("signing_key.pem") {
            cert = String(localized: "Built in"); certReady = true
        } else {
            cert = String(localized: "Missing"); certReady = false
        }

        var profile: String
        var profileReady: Bool
        if has(docs, "signing.mobileprovision") {
            profile = String(localized: "Added"); profileReady = true
        } else if hasBundle("signing.mobileprovision") {
            profile = String(localized: "Built in"); profileReady = true
        } else if hasBundle("embedded.mobileprovision") {
            profile = String(localized: "Freeside's own"); profileReady = true
        } else {
            profile = String(localized: "Missing"); profileReady = false
        }

        let hasFile = profileReady
        if !hasFile, AppleAccount.shared.isSignedIn { (profile, profileReady) = (String(localized: "Created when needed"), true) }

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

    /// Takes the place of whatever was there. When something goes wrong the old one is back. Check the password before.
    @discardableResult
    static func saveP12(_ data: Data, password: String) -> Bool {
        let places = (file: docs.appendingPathComponent("signing.p12"), password: docs.appendingPathComponent("signing_p12_password"))
        let old = (file: try? Data(contentsOf: places.file), password: try? Data(contentsOf: places.password))
        guard writeSynced(data, to: places.file), writeSynced(Data(password.utf8), to: places.password) else {
            for (data, place) in [(old.file, places.file), (old.password, places.password)] {
                if let data { writeSynced(data, to: place) } else { try? FileManager.default.removeItem(at: place) }
            }
            return false
        }
        // Only now, so there is always one that works.
        for other in ["signing_cert.pem", "signing_key.pem"] { try? FileManager.default.removeItem(at: docs.appendingPathComponent(other)) }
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
        do {
            let certificate = try SigningCertificate.open(data, password: password)
            guard !SigningCertificate.hasExpired(certificate) else { return .expired }
        } catch SigningCertificate.Problem.wrongPassword {
            return .wrongPassword
        } catch SigningCertificate.Problem.noKey {
            return .noKey
        } catch {
            return .wrongCertificateFile
        }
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
        guard let certificate = try? SigningCertificate.open(data, password: password) else { return false }
        return !SigningCertificate.hasExpired(certificate)
    }
}

/// Your certificate and profile. Picking the files first, other apps second.
struct SigningIdentityPage: View {
    /// A problem handed over by the store callback, shown once the page is up.
    var startupProblem: SigningProblem?
    @State private var status = SigningIdentityStatus.current()
    /// Creating, adding and showing the certificate.
    @State private var sheet: CertificateSheet.Start?
    /// Only for the profile. With two pickers on a page SwiftUI only opens the last one.
    @State private var isPicking = false
    @State private var popup: Popup?
    @State private var profiles: [SigningProfile] = []
    private let account = AppleAccount.shared

    private var container: ContainerRuntime.Kind? { ContainerRuntime.kind }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Freeside signs apps with your own certificate. It stays on this iPhone unless you export it")
                .style(.line, Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
            Text("Freeside uses one profile for every app. Add another only if you want a separate App ID for an app.")
                .style(.line, Palette.faint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)

            if let container {
                Note(icon: "warning", color: Palette.warn, text: container.notice).padding(.horizontal, 18)
            }

            GroupCard {
                StatusRow(icon: "key", title: String(localized: "Certificate"), value: status.certificate,
                          color: status.certReady ? Palette.good : Palette.warn, sign: status.certReady ? .check : .warning)
                StatusRow(icon: "verified", title: String(localized: "Profile"), value: status.profile,
                          color: status.profileReady ? Palette.good : Palette.warn, sign: status.profileReady ? .check : .warning)
            }

            if profiles.count > 1 {
                GroupCard(title: String(localized: "Saved profiles")) {
                    ForEach(profiles) { profile in
                        Row(icon: "verified", title: profile.displayName,
                            line: profile.wildcard ? String(localized: "Works for any app") : profile.appID) { EmptyView() }
                    }
                }
            }

            CertificateCard(sheet: $sheet)

            Group {
                GroupCard(title: String(localized: "Or get it from")) {
                    choice("sidestore", "SideStore") { openStore(.sideStore) }
                    choice("altstore", "AltStore") { openStore(.altStore) }
                    choice("zeus", "Zeus") { popup = zeus }
                }

                GroupCard(title: String(localized: "Profile")) {
                    choice("folder", String(localized: "Add a file"), String(localized: "A .mobileprovision file")) { isPicking = true }
                    NavigationLink { AccountPage() } label: {
                        Row(icon: account.isSignedIn ? "account" : "apple",
                            title: account.isSignedIn ? account.shownName : String(localized: "Sign in with Apple ID"),
                            line: String(localized: "Freeside creates profiles for you")) { Chevron() }
                    }
                    .buttonStyle(Pressable())
                }
            }
            .disabled(container != nil)
            .opacity(container == nil ? 1 : 0.45)

            if status.canRemove, container == nil {
                QuietButton(title: String(localized: "Remove certificate"), icon: "trash", color: Palette.fail) {
                    popup = Popup(
                        icon: "key", color: Palette.steel, title: String(localized: "Remove your certificate?"),
                        text: String(localized: "Your apps stay but you can't install or update any until you add one again"),
                        choices: [.init(title: String(localized: "Remove"), icon: "trash", look: .danger) { withAnimation(Motion.glide) { removeImported() } }]
                    )
                }
            }
        }
        .animation(Motion.glide, value: status.ready)
        .padding(.top, 4)
        .page(String(localized: "Signing"))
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
            handleProfile(result)
        }
        .popup($popup)
    }

    private var zeus: Popup {
        Popup(
            icon: "zeus", title: String(localized: "Get it from Zeus"), text: "",
            steps: [
                String(localized: "Open Zeus and tap Certificate"),
                String(localized: "Tap Export Certificate and copy the password it shows"),
                String(localized: "Come back and pick Zeus Certificate.p12 from the Zeus folder")
            ],
            choices: [
                .init(title: String(localized: "Open Zeus"), icon: "open") { openZeus() },
                .init(title: String(localized: "Pick the file"), icon: "folder", look: .second) { sheet = .add }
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
            popup.choices = [.init(title: String(localized: "Pick the file"), icon: "folder") { sheet = .add }]
            popup.cancel = String(localized: "Close")
        }
        show(popup)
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
