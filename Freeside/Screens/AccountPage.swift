import SwiftUI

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
    @State private var certificate: CertificateSheet.Start?

    /// Installed or saved, and without a profile of their own.
    private var without: [AppItem] { library.apps.filter { $0.canBeChanged && profiles.match($0) == nil } }

    var body: some View {
        VStack(spacing: 22) {
            if let email = account.email { signedIn(email) } else { signedOut }
            CertificateCard(sheet: $certificate)
            if account.isSignedIn { profileList }
            phone
            GroupCard(title: String(localized: "Signing in")) {
                NavigationLink { ServersPage() } label: { link("server", String(localized: "Sign-in servers"), SignInServers.shared.chosenName) }
                    .buttonStyle(Pressable())
            }
            if account.isSignedIn {
                QuietButton(title: String(localized: "Sign out"), color: Palette.fail) { popup = signOut }
            }
        }
        .animation(Motion.glide, value: profiles.all)
        .animation(Motion.glide, value: account.email)
        .padding(.top, 8)
        .page(String(localized: "Account"))
        .task(id: account.email) { await account.refresh() }
        .popup($popup)
        .undoBar(gone) { gone = nil }
        .sheet(isPresented: $isSigningIn, onDismiss: finishSigningIn) { ProfileSheet(app: app, isSure: true) { made = $0 } }
        .sheet(isPresented: $isPairing, onDismiss: { if pairing.isKnown, pairing.hasFile { gone = Gone(text: String(localized: "Freeside knows this iPhone now"), isGood: true) } }) { PairingSheet() }
        .sheet(item: $creating, onDismiss: offerNewProfile) { app in
            ProfileSheet(app: app) { made = $0 }.onAppear { (last, made) = (app, nil) }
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
                .init(label: String(localized: "Account"), value: account.hasLimit ? String(localized: "Free") : String(localized: "Paid")),
                .init(label: String(localized: "App IDs left"),
                      value: !account.hasLimit ? String(localized: "No limit") : account.isKnown ? "\(account.left)" : "–"),
                .init(label: profiles.all.count == 1 ? String(localized: "Profile") : String(localized: "Profiles"), value: "\(profiles.all.count)")
            ], isGlass: false)

            GroupCard(title: String(localized: "Apple ID")) {
                Row(icon: "developer", title: String(localized: "Team"), value: profiles.teamID)
                NavigationLink { AppIDsPage() } label: {
                    link("id", String(localized: "App IDs"), account.isKnown ? String(format: String(localized: "%lld in use"), account.appIDs.count) : "")
                }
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
                Row(icon: "verified", title: String(localized: "Your app gets its own profile"),
                    line: String(format: String(localized: "Apple creates it for %@"), app?.shownName ?? String(localized: "you"))) { EmptyView() }
                Row(icon: "tweak", title: String(localized: "More things work"), line: String(localized: "Like Now Playing and saved passwords")) { EmptyView() }
                Row(icon: "account", title: String(localized: "Any free Apple ID is enough"),
                    line: String(format: String(localized: "It covers %lld new App IDs every 7 days"), AppleAccount.limit)) { EmptyView() }
            }

            VStack(spacing: 10) {
                Pill(title: String(localized: "Sign in with Apple ID"), icon: "apple", wide: true, loud: true) { isSigningIn = true }
                Text("Your password goes straight to Apple and is never saved")
                    .font(.footnote).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Never shows the ID itself.
    private var phone: some View {
        GroupCard(title: String(localized: "This iPhone")) {
            Button { if pairing.hasFile { popup = changePairing } else { isPairing = true } } label: {
                Row(icon: "phone", title: String(localized: "Pairing file"),
                    line: pairing.isKnown ? String(localized: "Freeside knows this iPhone") : String(localized: "Only for your own profiles")) {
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
        Popup(icon: "phone", color: Palette.steel, title: String(localized: "Your pairing file"),
              text: String(localized: "It only stops working when you reset your iPhone or change its passcode"), choices: [
            .init(title: String(localized: "Make a new one")) { isPairing = true },
            .init(title: String(localized: "Remove it"), icon: "trash", look: .second) {
                pairing.remove()
                gone = Gone(text: String(localized: "The pairing file is gone"), isGood: true)
            }
        ])
    }

    private func finishSigningIn() {
        guard account.isSignedIn else { return }
        if app != nil, let made { return hasProfile(made) }
        gone = Gone(text: String(format: String(localized: "You're signed in as %@"), account.shownName), isGood: true)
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
            icon: "account", color: Palette.steel, title: String(localized: "Sign out?"),
            text: String(localized: "Your apps and profiles stay. You only sign in again for new profiles"),
            choices: [.init(title: String(localized: "Sign out")) {
                account.signOut()
                gone = Gone(text: String(localized: "You're signed out"), isGood: true)
            }]
        )
    }

    // MARK: Profiles

    private var profileList: some View {
        GroupCard(title: String(localized: "Profiles")) {
            ForEach(profiles.all) { profile in
                AppRow(art: library.art(of: profile.name), name: profile.name, title: profile.name,
                       line: profile.fitsAnyApp ? String(localized: "Fits any app") : profile.appID) {
                    Button { remove(profile) } label: {
                        Icon("trash", size: 20).foregroundStyle(Palette.quiet).frame(width: 44, height: 44)
                    }
                    .buttonStyle(Pressable())
                    .padding(.trailing, -13)
                    .accessibilityLabel(String(format: String(localized: "Remove the profile for %@"), profile.name))
                }
            }
            if account.isSignedIn, !without.isEmpty {
                Menu {
                    ForEach(without) { app in Button(app.shownName) { creating = app } }
                } label: {
                    Row(icon: "plus", iconColor: Palette.steel, title: String(localized: "Create a profile")) { EmptyView() }
                }
            }
        }
    }

    private func remove(_ profile: SigningProfile) {
        // Without its profile the app would ask for a new one with the next install, so the switch goes off with it.
        let users = library.apps(using: profile)
        for app in users { library.use(false, profileOf: app) }
        withAnimation(Motion.glide) { profiles.remove(profile) }
        gone = Gone(text: String(format: String(localized: "The profile for %@ is gone"), profile.name)) {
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
            gone = Gone(text: String(format: String(localized: "%@ uses the App ID of %@"),
                                     app.shownName, account.name(of: made) ?? String(localized: "another app")), isGood: true)
            return
        }
        gone = Gone(text: String(format: String(localized: "%@ has its profile"), app.shownName),
                    isGood: true, button: String(localized: "Use it")) { library.use(true, profileOf: app) }
    }
}

/// The App IDs Apple knows for this account.
private struct AppIDsPage: View {
    @Environment(AppLibrary.self) private var library
    private let account = AppleAccount.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(!account.isKnown
                 ? String(format: String(localized: "Only a new App ID uses one of your %lld weekly slots. Apple hasn't said how many you have left yet"), AppleAccount.limit)
                 : account.hasLimit
                 ? String(format: String(localized: "Only a new App ID uses one of your %lld weekly slots. You have %lld left. Reusing an App ID already on your account costs nothing, and installing without Use profile App ID costs nothing too"), AppleAccount.limit, account.left)
                 : String(localized: "Only a new App ID uses a slot, and your paid account has no weekly limit. You can reuse one of these for another app in its Install options, or install without Use profile App ID"))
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
        .page(String(localized: "App IDs"))
    }
}
