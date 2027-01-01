import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Everything about the Apple ID in one place: who is signed in, App IDs, profiles, and signing out.
/// Signed out there is only the way to sign in. Nobody needs it to install apps.
struct AccountPage: View {
    /// Opened from its Install options, so it gets its profile right after signing in.
    var app: AppItem?
    /// It has one now, with this App ID, or its own when that is empty. Whoever opened the page takes it from there.
    var hasProfile: (String) -> Void = { _ in }
    @Environment(AppLibrary.self) private var library
    private let account = AppleAccount.shared
    private let profiles = SigningProfiles.shared
    private let pairing = Pairing.shared
    @State private var isSigningIn = false
    @State private var isPairing = false
    /// The App ID of the profile that was just created. Empty for the app's own, nil when there is none.
    @State private var made: String?
    @State private var creating: AppItem?
    @State private var popup: Popup?
    @State private var gone: Gone?
    @State private var certReady = SigningIdentityStatus.current().certReady
    @State private var isImportingCertificate = false
    @State private var isSigningInForCertificate = false
    @State private var isCreatingCertificate = false
    @State private var exported: ExportedCertificate?

    /// Installed or saved, and without a profile of their own.
    private var without: [AppItem] { library.apps.filter { $0.canBeChanged && profiles.match($0) == nil } }

    var body: some View {
        VStack(spacing: 22) {
            if let email = account.email { signedIn(email) } else { signedOut }
            if account.isSignedIn { profileList }
            phone
            certificateCard
            GroupCard(title: "Signing in") {
                NavigationLink { ServersPage() } label: { link("server", "Sign-in servers", SignInServers.shared.chosenName) }
                    .buttonStyle(Pressable())
            }
            if account.isSignedIn {
                QuietButton(title: "Sign out", color: Palette.fail) { popup = signOut }
            }
        }
        .animation(Motion.glide, value: profiles.all)
        .animation(Motion.glide, value: account.email)
        .padding(.top, 8)
        .page("Account")
        .task(id: account.email) { await account.refresh() }
        .popup($popup)
        .undoBar(gone) { gone = nil }
        .fileImporter(isPresented: $isImportingCertificate, allowedContentTypes: [.data]) { handleCertificateImport($0) }
        .sheet(item: $exported) { CertificateExportSheet(exported: $0) }
        .sheet(isPresented: $isSigningInForCertificate, onDismiss: finishCertificateSignIn) { ProfileSheet(app: nil) }
        .sheet(isPresented: $isCreatingCertificate) {
            CertificateCreationSheet {
                certReady = true
                gone = Gone(text: "Certificate created", isGood: true)
            }
        }
        .onAppear { certReady = SigningIdentityStatus.current().certReady }
        .onReceive(NotificationCenter.default.publisher(for: .signingIdentityChanged)) { _ in
            certReady = SigningIdentityStatus.current().certReady
        }
        .sheet(isPresented: $isSigningIn, onDismiss: finishSigningIn) { ProfileSheet(app: app, isSure: true) { made = $0 } }
        .sheet(isPresented: $isPairing, onDismiss: { if pairing.isKnown, pairing.hasFile { gone = Gone(text: "Freeside knows this iPhone now", isGood: true) } }) { PairingSheet() }
        .sheet(item: $creating, onDismiss: offerNewProfile) { app in
            ProfileSheet(app: app) { made = $0 }.onAppear { (last, made) = (app, nil) }
        }
    }

    // MARK: Certificate

    /// Export the signing certificate as a .p12 with the password that opens it, or import one from Files.
    private var certificateCard: some View {
        GroupCard(title: "Certificate") {
            if certReady {
                Button { exportCertificate() } label: {
                    Row(icon: "key", title: "Export certificate", line: "Save your .p12 file and password") { Chevron() }
                }
                .buttonStyle(Pressable())
            } else {
                Button { createCertificate() } label: {
                    Row(icon: "apple", title: "Create certificate", line: "With your Apple ID — free accounts work") { Chevron() }
                }
                .buttonStyle(Pressable())
            }
            Button { isImportingCertificate = true } label: {
                Row(icon: "key", title: "Import certificate", line: "Pick a .p12 and type its password") { Chevron() }
            }
            .buttonStyle(Pressable())
        }
    }

    private func createCertificate() {
        if account.isSignedIn { isCreatingCertificate = true }
        else { isSigningInForCertificate = true }
    }

    private func finishCertificateSignIn() {
        guard account.isSignedIn else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            isCreatingCertificate = true
        }
    }

    private func exportCertificate() {
        do {
            let made = try CertificateExport.make()
            let url = try CertificateExport.write(made.data)
            exported = ExportedCertificate(url: url, password: made.password)
        } catch let failure as CertificateExport.Failure {
            show(.problem(failure.title, failure.text))
        } catch {
            show(.problem("Couldn't export certificate", "Try again"))
        }
    }

    private func handleCertificateImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            show(.problem(SigningProblem.unreadable.title, SigningProblem.unreadable.text))
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                show(.problem(SigningProblem.unreadable.title, SigningProblem.unreadable.text))
                return
            }
            let ext = url.pathExtension.lowercased()
            guard ext == "p12" || ext == "pfx" || data.starts(with: [0x30, 0x82]) else {
                show(.problem(SigningProblem.wrongCertificateFile.title, SigningProblem.wrongCertificateFile.text))
                return
            }
            show(Popup(
                icon: "key", color: Palette.steel, title: "Certificate password",
                text: "Type the password that came with \(url.lastPathComponent)",
                field: .init(prompt: "Password", done: "Import certificate") { password in
                    importP12(data, name: url.lastPathComponent, password: password)
                }
            ))
        }
    }

    private func importP12(_ data: Data, name: String, password: String) {
        guard SigningIdentityImport.validate(data, password: password) else {
            show(.problem(SigningProblem.wrongPassword.title, SigningProblem.wrongPassword.text))
            return
        }
        guard SigningIdentityImport.saveP12(data, password: password) else {
            show(.problem(SigningProblem.notSaved.title, SigningProblem.notSaved.text))
            return
        }
        certReady = true
        gone = Gone(text: "Certificate imported", isGood: true)
    }

    /// Waits until the picker or the password sheet has gone, or the next pop-up would not open.
    private func show(_ popup: Popup) {
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            self.popup = popup
        }
    }

    // MARK: Who

    private func signedIn(_ email: String) -> some View {
        VStack(spacing: 22) {
            VStack(spacing: 0) {
                Avatar(size: 88)
                Text(account.shownName).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                    .padding(.top, 12)
                    .accessibilityAddTraits(.isHeader)
                if !account.name.isEmpty { Text(email).style(.line, Palette.quiet).padding(.top, 2) }
            }
            .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)

            QuickFacts(facts: [
                .init(label: "Account", value: account.hasLimit ? "Free" : "Paid"),
                .init(label: "App IDs left", value: !account.hasLimit ? "No limit" : account.isKnown ? "\(account.left)" : "–"),
                .init(label: profiles.all.count == 1 ? "Profile" : "Profiles", value: "\(profiles.all.count)")
            ], isGlass: false)

            GroupCard(title: "Apple ID") {
                Row(icon: "developer", title: "Team", value: profiles.teamID)
                NavigationLink { AppIDsPage() } label: { link("id", "App IDs", account.isKnown ? "\(account.appIDs.count) in use" : "") }
                    .buttonStyle(Pressable())
            }
        }
    }

    /// Plain, as people know it from the Settings of the iPhone, with a few words about what it is good for.
    private var signedOut: some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Avatar(size: 76).padding(.bottom, 8)
                Text("Sign in to use profiles").font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("This is optional and your apps install without it").style(.line, Palette.quiet)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.top, 6)

            GroupCard {
                Row(icon: "verified", title: "Your app gets its own profile", line: "Apple creates it for \(app?.shownName ?? "you")") { EmptyView() }
                Row(icon: "tweak", title: "More things work", line: "Like Now Playing and saved passwords") { EmptyView() }
                Row(icon: "account", title: "Any free Apple ID is enough", line: "It covers \(AppleAccount.limit) new App IDs every 7 days") { EmptyView() }
            }

            VStack(spacing: 10) {
                Pill(title: "Sign in with Apple ID", icon: "apple", wide: true, loud: true) { isSigningIn = true }
                Text("Your password goes straight to Apple and is never saved")
                    .font(.footnote).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Never shows the ID itself.
    private var phone: some View {
        GroupCard(title: "This iPhone") {
            Button { if pairing.hasFile { popup = changePairing } else { isPairing = true } } label: {
                Row(icon: "phone", title: "Pairing file",
                    line: pairing.isKnown ? "Freeside knows this iPhone" : "Only for your own profiles") {
                    HStack(spacing: 6) {
                        if pairing.isKnown { Icon("check", size: 19).foregroundStyle(Palette.good) } else { Text("Not yet").style(.row, Palette.quiet) }
                        Chevron()
                    }
                }
            }
            .buttonStyle(Pressable())
        }
    }

    private var changePairing: Popup {
        Popup(icon: "phone", color: Palette.steel, title: "Your pairing file", text: "It only stops working when you reset your iPhone or change its passcode", choices: [
            .init(title: "Make a new one") { isPairing = true },
            .init(title: "Remove it", icon: "trash", look: .second) {
                pairing.remove()
                gone = Gone(text: "The pairing file is gone", isGood: true)
            }
        ])
    }

    private func finishSigningIn() {
        guard account.isSignedIn else { return }
        if app != nil, let made { return hasProfile(made) }
        gone = Gone(text: "You're signed in as \(account.shownName)", isGood: true)
    }

    private func link(_ icon: String, _ title: String, _ value: String) -> some View {
        Row(icon: icon, title: title) {
            HStack(spacing: 6) {
                Text(value).style(.row, Palette.quiet)
                Chevron()
            }
        }
    }

    private var signOut: Popup {
        Popup(
            icon: "account", color: Palette.steel, title: "Sign out?", text: "Your apps and profiles stay. You only sign in again for new profiles",
            choices: [.init(title: "Sign out") {
                account.signOut()
                gone = Gone(text: "You're signed out", isGood: true)
            }]
        )
    }

    // MARK: Profiles

    private var profileList: some View {
        GroupCard(title: "Profiles") {
            ForEach(profiles.all) { profile in
                AppRow(art: library.art(of: profile.name), name: profile.name, title: profile.name, line: profile.fitsAnyApp ? "Fits any app" : profile.appID) {
                    Button { remove(profile) } label: {
                        Icon("trash", size: 20).foregroundStyle(Palette.quiet).frame(width: 44, height: 44)
                    }
                    .buttonStyle(Pressable())
                    .padding(.trailing, -13)
                    .accessibilityLabel("Remove the profile for \(profile.name)")
                }
            }
            if account.isSignedIn, !without.isEmpty {
                Menu {
                    ForEach(without) { app in Button(app.shownName) { creating = app } }
                } label: {
                    Row(icon: "plus", iconColor: Palette.steel, title: "Create a profile") { EmptyView() }
                }
            }
        }
    }

    private func remove(_ profile: SigningProfile) {
        // Without its profile the app would ask for a new one with the next install, so the switch goes off with it.
        let users = library.apps(using: profile)
        for app in users { library.use(false, profileOf: app) }
        withAnimation(Motion.glide) { profiles.remove(profile) }
        gone = Gone(text: "The profile for \(profile.name) is gone") {
            profiles.bringBack(profile)
            for app in users { library.set(app.options, for: app) }
        }
    }

    /// The app the sheet was about. `creating` is nil again when it has closed.
    @State private var last: AppItem?

    /// Use profile App ID stays off by itself. Turning it on is one tap away.
    private func offerNewProfile() {
        guard let app = last.flatMap(library.find), let made else { return }
        if !made.isEmpty {
            // Chosen for this app on purpose, so there is nothing left to ask.
            library.use(true, profileOf: app, appID: made)
            gone = Gone(text: "\(app.shownName) uses the App ID of \(account.name(of: made) ?? "another app")", isGood: true)
            return
        }
        gone = Gone(text: "\(app.shownName) has its profile", isGood: true, button: "Use it") { library.use(true, profileOf: app) }
    }
}

/// The exported .p12, its password, and the system share sheet for saving it to Files.
private struct CertificateExportSheet: View {
    let exported: ExportedCertificate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet {
            VStack(spacing: 22) {
                SheetHeader(picture: .icon("key", Palette.steel), title: "Certificate ready",
                            text: "Save \(exported.url.lastPathComponent) and keep the password safe")

                VStack(alignment: .leading, spacing: 6) {
                    Text("Password").font(.footnote).foregroundStyle(Palette.faint)
                    Text(exported.password.isEmpty ? "No password" : exported.password)
                        .font(.body.monospaced()).foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .softBox()

                VStack(spacing: 8) {
                    ShareLink(item: exported.url) {
                        HStack(spacing: 8) {
                            Icon("share", size: 20)
                            Text("Save or share .p12").font(.body.weight(.semibold))
                        }
                        .foregroundStyle(Palette.onInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.ink)
                    .controlSize(.large)
                    Pill(title: "Copy password", icon: "copy", wide: true) {
                        UIPasteboard.general.string = exported.password
                    }
                    QuietButton(title: "Done") { dismiss() }
                }
            }
        }
    }
}

/// The App IDs Apple knows for this account.
private struct AppIDsPage: View {
    @Environment(AppLibrary.self) private var library
    private let account = AppleAccount.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(!account.isKnown ? "Only a new App ID uses one of your \(AppleAccount.limit) weekly slots. Apple hasn't said how many you have left yet" : account.hasLimit
                ? "Only a new App ID uses one of your \(AppleAccount.limit) weekly slots. You have \(account.left) left. Reusing an App ID already on your account costs nothing, and installing without Use profile App ID costs nothing too"
                : "Only a new App ID uses a slot, and your paid account has no weekly limit. You can reuse one of these for another app in its Install options, or install without Use profile App ID")
                .style(.line, Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
            if !account.appIDs.isEmpty {
                GroupCard {
                    ForEach(account.appIDs) { item in AppRow(art: library.art(of: item.name), name: item.name, title: item.name, line: item.id) { EmptyView() } }
                }
            }
        }
        .padding(.top, 4)
        .page("App IDs")
    }
}
