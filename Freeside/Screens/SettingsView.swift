import SwiftUI

struct SettingsView: View {
    @Environment(Device.self) private var device
    @Environment(AppLibrary.self) private var library
    @Environment(AppUpdate.self) private var updates
    @Environment(\.show) private var show
    @Environment(LogStore.self) private var log
    @Environment(\.openURL) private var openURL
    @State private var signingStatus = SigningIdentityStatus.current()
    @State private var popup: Popup?
    @State private var tapCount = 0
    @State private var tapReset: Task<Void, Never>?
    @State private var showsDesignPreview = false

    private var tweaks: Int { TweakFiles.all.count }

    private var inContainer: Bool { ContainerRuntime.kind != nil }

    var body: some View {
        VStack(spacing: 22) {
            account
            GroupCard(title: String(localized: "Device Access")) {
                StatusRow(icon: "access", title: String(localized: "Status"), value: device.verificationTitle,
                          color: device.verificationColor, sign: device.verificationSign)
                Row(icon: "clock", title: String(localized: "Last started"), value: device.lastVerified)
                if device.isOSVersionSupported, !inContainer, signingStatus.ready {
                    Button { show(.verify) } label: {
                        Row(icon: "refresh", title: device.isRunning ? String(localized: "Start again") : String(localized: "Start Device Access")) { Chevron() }
                    }
                    .buttonStyle(Pressable())
                    .disabled(device.verification == .running)
                }
            }
            GroupCard(title: String(localized: "Signing")) {
                NavigationLink { SigningIdentityPage() } label: {
                    StatusRow(icon: "key", title: String(localized: "Certificate"), value: signingStatus.title,
                              color: signingStatus.color, sign: .more)
                }
                .buttonStyle(Pressable())
                StatusRow(icon: "verified", title: String(localized: "Profile"), value: device.profileTitle,
                          color: device.profileColor, sign: device.profileSign)
            }
            GroupCard(title: String(localized: "App")) {
                version
                NavigationLink { TweaksPage() } label: {
                    Row(icon: "tweak", title: String(localized: "Tweaks")) {
                        HStack(spacing: 6) {
                            if tweaks > 0 { Text("\(tweaks)").style(.row, Palette.quiet) }
                            Chevron()
                        }
                    }
                }
                .buttonStyle(Pressable())
            }
            GroupCard(title: String(localized: "Help")) {
                NavigationLink { LogsView() } label: {
                    Row(icon: "logs", title: String(localized: "Logs")) { Chevron() }
                }
                .buttonStyle(Pressable())
                Button { popup = .report(report) } label: {
                    Row(icon: "warning", title: String(localized: "Report a problem")) { Chevron() }
                }
                .buttonStyle(Pressable())
            }
            about
        }
        .padding(.top, 8)
        .onAppear {
            signingStatus = SigningIdentityStatus.current()
        }
        .onDisappear { tapReset?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .signingIdentityChanged)) { _ in
            signingStatus = SigningIdentityStatus.current()
        }
        .page(String(localized: "Settings"), isTab: true)
        .navigationDestination(isPresented: $showsDesignPreview) { DesignPreviewPage() }
        .popup($popup)
    }

    /// At the very top, as people know it from the Settings of the iPhone.
    private var account: some View {
        let account = AppleAccount.shared
        return NavigationLink { AccountPage() } label: {
            HStack(spacing: 14) {
                Avatar(size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.isSignedIn ? account.shownName : String(localized: "Sign in to use profiles")).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
                        .minimumScaleFactor(0.7)
                    Text(account.email ?? String(localized: "Optional and free")).style(.line, Palette.quiet)
                        .lineLimit(account.isSignedIn ? 1 : nil).truncationMode(.middle)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Chevron()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .contentShape(.rect)
            .onCard()
        }
        .buttonStyle(Pressable())
    }

    private func report() {
        UIPasteboard.general.string = log.exportText
        openURL(GitHubLink.report)
    }

    /// Leads to the new version when there is one.
    @ViewBuilder private var version: some View {
        if updates.hasUpdate {
            Link(destination: updates.releaseURL) {
                StatusRow(icon: "version", title: String(localized: "Version"),
                          value: String(format: String(localized: "%@ is out"), updates.latestVersion), color: Palette.good, sign: .more)
            }
            .buttonStyle(Pressable())
        } else {
            Row(icon: "version", title: String(localized: "Version"), value: updates.currentVersion)
        }
    }

    /// Plain text on the page, without glass. Kept in step with the README.
    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("About").style(.label, Palette.quiet).accessibilityAddTraits(.isHeader)
            Text("On-device IPA signer and installer built on lara-f2 / lara-nonce and Terminus. Open source under AGPL-3.0. Not made or approved by Apple.")
                .style(.line, Palette.faint)
                .fixedSize(horizontal: false, vertical: true)
            Text("Icons by 480 Design under CC BY 4.0").style(.line, Palette.faint)
            Button(action: developerTapped) {
                HStack(spacing: 10) {
                    Icon("github", size: 26).foregroundStyle(Palette.ink)
                    Text("Developed by enzoreael").style(.row).fontWeight(.medium)
                }
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(Pressable())
            .accessibilityHint("Opens Freeside on GitHub")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
    }

    /// One tap opens GitHub. Three taps in a row open the hidden Design preview.
    /// The single tap waits a moment so the first tap of a triple tap does not
    /// open GitHub before the third one arrives.
    private func developerTapped() {
        tapReset?.cancel()
        tapCount += 1
        if tapCount >= 3 {
            tapCount = 0
            tapReset = nil
            showsDesignPreview = true
            return
        }
        let count = tapCount
        tapReset = Task {
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            if count == 1 { openURL(GitHubLink.address) }
            tapCount = 0
        }
    }
}

/// The hidden preview controls, reached by triple-tapping the credit in Settings.
/// Works in release builds too, so every state can be looked at on a real phone.
struct DesignPreviewPage: View {
    @Environment(Device.self) private var device
    @Environment(AppLibrary.self) private var library
    @Environment(\.show) private var show
    @State private var pretendsSigning = SigningIdentityStatus.pretendsReady

    var body: some View {
        @Bindable var device = device
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose a state to look at. Pretending an IPA was shared adds a sample to your library; the rest only simulate states. Everything starts off.")
                .style(.line, Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
            Group {
                GroupCard(title: String(localized: "Runs")) {
                    Row(title: String(localized: "Next run fails with")) {
                        Picker("Next run fails with", selection: $device.failsNext) {
                            Text("Nothing").tag(Problem?.none)
                            ForEach(Problem.allCases, id: \.self) { Text($0.rawValue).tag(Problem?.some($0)) }
                        }
                        .labelsHidden()
                        .tint(Palette.steel)
                    }
                }
                GroupCard(title: String(localized: "Device and signing")) {
                    Toggle(isOn: $pretendsSigning) {
                        Text("Pretend signing is set up").style(.row)
                    }
                    .tint(Palette.steel)
                    .padding(.horizontal, 18)
                    .frame(minHeight: Metrics.row)
                    .onChange(of: pretendsSigning) { _, on in
                        SigningIdentityStatus.pretendsReady = on
                    }
                    Toggle(isOn: $device.pretendsUnsupported) {
                        Text("Pretend unsupported iOS").style(.row)
                    }
                    .tint(Palette.steel)
                    .padding(.horizontal, 18)
                    .frame(minHeight: Metrics.row)
                }
                GroupCard(title: String(localized: "Samples")) {
                    Button {
                        let added = library.add(Sample.files[0])
                        show(.shared(added))
                    } label: {
                        Row(title: String(localized: "Pretend an IPA was shared")) { EmptyView() }
                    }
                    .buttonStyle(Pressable())
                    Button { device.showRestartNeeded() } label: {
                        Row(title: String(localized: "Show Restart Needed")) { EmptyView() }
                    }
                    .buttonStyle(Pressable())
                    Button { device.restart() } label: {
                        Row(title: String(localized: "Pretend it restarted")) { EmptyView() }
                    }
                    .buttonStyle(Pressable())
                    Button {
                        device.failsNext = nil
                        device.pretendsUnsupported = false
                        pretendsSigning = false
                        SigningIdentityStatus.pretendsReady = false
                    } label: {
                        Row(title: String(localized: "Turn all preview states off")) { EmptyView() }
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
        .padding(.top, 8)
        .page(String(localized: "Design preview"))
        .onAppear {
            // Preview switches are never carried over from an earlier visit or
            // mistaken for the real signing state.
            device.failsNext = nil
            device.pretendsUnsupported = false
            SigningIdentityStatus.pretendsReady = false
            pretendsSigning = false
        }
    }
}
