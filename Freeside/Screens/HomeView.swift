import SwiftUI

/// The name on steel, then only what matters: is it running, what can I do, what happened.
struct HomeView: View {
    @Environment(Device.self) private var device
    @Environment(LogStore.self) private var log
    @Environment(AppLibrary.self) private var library
    @Environment(\.show) private var show
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var popup: Popup?
    @State private var signing = SigningIdentityStatus.current()
    @State private var showsSigning = false

    private var container: ContainerRuntime.Kind? { ContainerRuntime.kind }

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(spacing: 0) {
                    Hero().padding(.horizontal, -Metrics.margin)

                    if let message {
                        Banner(text: message.text, icon: message.icon, color: message.color).padding(.top, 12).transition(.opacity)
                    }

                    GroupCard(isGlass: true) {
                        StatusRow(icon: "access", title: String(localized: "Device Access"), value: device.verificationTitle,
                                  color: device.verificationColor, sign: device.verificationSign)
                        CompatibilityRow(version: device.osVersion, supported: device.isOSVersionSupported)
                        StatusRow(icon: "verified", title: String(localized: "Profile"), value: device.profileTitle,
                                  color: device.profileColor, sign: device.profileSign)
                        Button { showsSigning = true } label: {
                            StatusRow(icon: "key", title: String(localized: "Signing"), value: signing.title, color: signing.color,
                                      sign: signing.ready ? .check : .more)
                                .contentShape(.rect)
                        }
                        .buttonStyle(Pressable())
                        .accessibilityHint("Opens your certificate and profile")
                        StatusRow(icon: "developer", title: String(localized: "Developer Mode"),
                                  value: String(localized: "On"), color: Palette.good, sign: .check)
                    }
                    .environment(\.rowHeight, 45)
                    .padding(.top, message == nil ? 14 : 12)

                    // Nothing can be started here, so there is no button that does nothing.
                    if device.isOSVersionSupported, container == nil {
                        AccessButton(waiting: waiting.map { ($0.title, $0.app) }, start: {
                            if let waiting { show(.run(waiting.app, waiting.job, isSure: true)) } else { show(.verify) }
                        }, restart: {
                            log.add("$ restart", .command)
                            log.add("restarting the iPhone")
                            Task {
                                // When the panic works the phone restarts before this returns.
                                let ok = await DeviceService.shared.forcePanic()
                                if !ok { log.add("the restart request was refused", .error) }
                            }
                        }, openSigning: { showsSigning = true }, signingReady: signing.ready).padding(.top, 12)
                        if waiting != nil {
                            QuietButton(title: String(localized: "Only start device access")) {
                                library.waiting = nil
                                show(.verify)
                            }
                            .padding(.top, 2)
                            .padding(.bottom, -8)
                        }
                    }

                    utilities.padding(.top, 14)

                    logs
                        .padding(.top, 20)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.bottom, 14)
                .frame(minHeight: screen.size.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .blursAtTop()
        }
        .background(Palette.page, ignoresSafeAreaEdges: .all)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showsSigning) { SigningIdentityPage() }
        .onAppear { signing = SigningIdentityStatus.current() }
        .onReceive(NotificationCenter.default.publisher(for: .signingIdentityChanged)) { _ in
            signing = SigningIdentityStatus.current()
        }
    }

    /// An app that was about to be installed when the iPhone had to restart.
    private var waiting: (app: AppItem, job: Job, title: String)? {
        guard signing.ready, device.verification == .needsVerification || device.verification == .failed,
              let app = library.waitingApp, let job = library.waiting?.job else { return nil }
        return (app, job, String(format: String(localized: "Start and %@"), job.verb))
    }

    /// The one thing worth saying right now. Nothing when all is well.
    private var message: (text: String, color: Color, icon: String)? {
        if !device.isOSVersionSupported {
            return (String(format: String(localized: "Freeside needs %@"), Device.supportedRange), Palette.fail, "warning")
        }
        if let container { return (container.notice, Palette.warn, "warning") }
        if device.expiryNeedsReboot, device.isRunning {
            return (String(localized: "Restart your iPhone once to finish"), Palette.warn, "warning")
        }
        if !signing.ready { return (String(localized: "Add your certificate to get started"), Palette.lightSteel, "info") }
        if let waiting {
            let what = waiting.job == .update ? String(localized: "updated") : String(localized: "installed")
            let line = String(format: String(localized: "%@ is waiting to be %@"), waiting.app.shownName, what)
            return (line, Palette.lightSteel, "info")
        }
        return switch device.verification {
        case .failed: (String(localized: "Device access couldn't start"), Palette.fail, "warning")
        case .needsVerification: (String(localized: "Device access isn't running"), Palette.warn, "warning")
        case .needsRestart: (String(localized: "Restart your iPhone once to finish"), Palette.warn, "warning")
        case .ready, .running: nil
        }
    }

    /// Respring restarts SpringBoard. Panic crashes the kernel on purpose and
    /// restarts the whole phone.
    private var utilities: some View {
        GroupCard {
            Button {
                log.add("$ respring", .command)
                log.add("restarting the Home Screen")
                device.respring()
            } label: { utility(String(localized: "Respring"), String(localized: "Restarts the Home Screen"), icon: "refresh", color: Palette.ink) }
            Button {
                popup = .panic {
                    log.add("$ panic", .command)
                    Task {
                        // When the panic works the phone restarts before this returns.
                        let ok = await DeviceService.shared.forcePanic()
                        if ok { log.add("kernel panic requested", .warning) }
                        else { log.add("the panic request was refused", .error) }
                    }
                }
            } label: { utility(String(localized: "Panic"), String(localized: "Restarts your iPhone"), icon: "warning", color: Palette.fail) }
        }
        .buttonStyle(Pressable())
        .popup($popup)
    }

    private func utility(_ title: String, _ line: String, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Icon(icon, size: 20).foregroundStyle(color == Palette.ink ? Palette.quiet : color)
            Text(title).style(.row, color)
            Spacer(minLength: 8)
            if !textSize.isAccessibilitySize {
                Text(line).style(.line, Palette.faint).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    /// Straight on the page. The whole block opens the full log.
    private var logs: some View {
        NavigationLink { LogsView() } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Logs").style(.label, Palette.quiet)
                    Spacer()
                    Chevron()
                }
                if log.lines.isEmpty {
                    Text("Nothing here yet").style(.row, Palette.faint)
                } else {
                    LogPreview(lines: log.lines, fill: true)
                }
            }
            .padding(.horizontal, 18)
            .contentShape(.rect)
        }
        .buttonStyle(Pressable())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Logs")
        .accessibilityValue(log.lines.last?.message ?? String(localized: "Nothing here yet"))
        .accessibilityAddTraits(.isButton)
    }
}

/// The one thing to do on Home. White while it waits, green once the phone is ready.
private struct AccessButton: View {
    /// What it starts after device access, when an app was waiting for the restart.
    var waiting: (title: String, app: AppItem)?
    let start: () -> Void
    let restart: () -> Void
    let openSigning: () -> Void
    let signingReady: Bool
    @State private var popup: Popup?
    @State private var restarting = false
    @Environment(Device.self) private var device

    private enum Look { case start, starting, ready, restart, failed, signing }

    private var look: Look {
        let restarting = device.verification == .needsRestart
            || (device.verification == .ready && device.expiryNeedsReboot)
        if restarting { return .restart }
        guard signingReady else { return .signing }
        switch device.verification {
        case .ready: return .ready
        case .needsRestart: return .restart
        case .running: return .starting
        case .failed: return .failed
        case .needsVerification: return .start
        }
    }

    private var title: String {
        if restarting { return String(localized: "Restarting") }
        return switch look {
        case .start: waiting?.title ?? String(localized: "Start Device Access")
        case .starting: String(localized: "Starting")
        case .ready: String(localized: "Ready")
        case .restart: String(localized: "Restart iPhone")
        case .failed: waiting?.title ?? String(localized: "Try Again")
        case .signing: String(localized: "Set Up Signing")
        }
    }

    private var tint: Color {
        return switch look {
        case .start, .starting, .failed: Palette.ink
        case .signing: Palette.steel
        case .ready: Palette.good
        case .restart: Palette.warn
        }
    }

    /// Ready only says how it is. Restart iPhone asks first. Starting again lives in Settings.
    private var canTap: Bool {
        guard !restarting else { return false }
        return look == .start || look == .failed || look == .restart || look == .signing
    }

    private func press() {
        switch look {
        case .restart: popup = .restart(restartNow)
        case .signing: openSigning()
        default: start()
        }
    }

    private func restartNow() {
        guard !restarting else { return }
        restarting = true
        restart()
        Task {
            try? await Task.sleep(for: .seconds(8))
            restarting = false
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
    }

    /// The picture right before the name, so it is clear at a glance which app comes.
    private func name(of app: AppItem) -> some View {
        HStack(spacing: 6) {
            Artwork(art: app.shownArt, name: app.shownName, size: 22)
            label(app.shownName)
        }
    }

    var body: some View {
        Button(action: press) {
            HStack(spacing: 8) {
                if restarting {
                    ProgressView().controlSize(.small).tint(Palette.onInk)
                } else if look == .ready {
                    Icon("check", size: 22).transition(.scale.combined(with: .opacity))
                }
                if let app = waiting?.app, look == .start || look == .failed, !restarting {
                    // On two lines when the name is long or the text large, so the name is never cut off.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) { label(title); name(of: app) }
                        VStack(spacing: 4) { label(title); name(of: app) }
                    }
                } else {
                    label(title)
                }
            }
            .accessibilityElement(children: .combine)
            .foregroundStyle(Palette.onInk)
            .frame(maxWidth: .infinity, minHeight: 32)
            .contentTransition(.opacity)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(tint)
        .allowsHitTesting(canTap)
        .accessibilityRemoveTraits(canTap ? [] : .isButton)
        .popup($popup)
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-restarting-preview") {
                restarting = true
            }
            #endif
        }
    }
}

/// A short message above the status card.
private struct Banner: View {
    let text: String
    var icon = "warning"
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Icon(icon, size: 18).padding(.top, 1)
            Text(text)
                .font(TextStyle.label.font)
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 36)
        .glassEffect(.regular, in: .rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Logo and name on one line, on a short band that runs up behind the clock and stretches when pulled.
private struct Hero: View {
    var body: some View {
        HStack(spacing: 8) {
            Bird().fill(Palette.ink).frame(width: 66, height: 66)
            Text("freeside").font(.system(size: 44, weight: .semibold)).tracking(-1.7).foregroundStyle(Palette.ink)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 14)
        .background {
            Steel()
                .clipShape(.rect(bottomLeadingRadius: 36, bottomTrailingRadius: 36, style: .continuous))
                .padding(.top, -62)
                .visualEffect { band, space in
                    let pull = max(0, space.frame(in: .scrollView).minY)
                    return band.scaleEffect(y: 1 + pull / max(space.size.height, 1), anchor: .bottom)
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Freeside")
        .accessibilityAddTraits(.isHeader)
    }
}
