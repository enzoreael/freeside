import SwiftUI
import UniformTypeIdentifiers

/// Makes Freeside know this iPhone: three things to do in Settings, the code in big, done. Or a file that is there already.
struct PairingSteps<Header: View>: View {
    /// What goes on by itself after this.
    var next: String?
    /// Goes back or closes, without having paired.
    let leave: () -> Void
    let then: () -> Void
    @ViewBuilder let header: (_ title: String, _ line: String, _ isProblem: Bool) -> Header

    private let pairing = Pairing.shared
    @State private var isPicking = false

    var body: some View {
        VStack(spacing: 22) {
            header(title, pairing.problem?.words ?? line, pairing.problem != nil)
            Group {
                if let code { CodeBoxes(code: code, isRight: false) } else { steps }
            }
            .transition(.blurReplace)
            buttons
        }
        .animation(Motion.glide, value: pairing.stage)
        .animation(Motion.glide, value: pairing.problem)
        .sensoryFeedback(.error, trigger: pairing.problem) { _, new in new != nil }
        .sensoryFeedback(.success, trigger: pairing.stage) { _, new in new == .paired }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.propertyList, .xml, .data]) { result in
            if case .success(let url) = result { pairing.add(url) }
        }
        .onAppear { pairing.reset() }
        .onDisappear { pairing.stop() }
        .task(id: pairing.stage) {
            guard pairing.stage == .paired else { return }
            // Long enough to see that it worked.
            try? await Task.sleep(for: .milliseconds(1400))
            if !Task.isCancelled { then() }
        }
    }

    private var code: String? { if case .code(let code) = pairing.stage { code } else { nil } }

    private var title: String {
        switch pairing.stage {
        case .idle: pairing.canCreate ? String(localized: "Pair your iPhone once") : String(localized: "Add a pairing file")
        case .starting, .waiting: String(localized: "Now go to Settings")
        case .code: String(localized: "Type in this code")
        case .paired: String(localized: "Your iPhone is paired")
        }
    }

    private var line: String {
        switch pairing.stage {
        case .idle: String(localized: "Apple needs to know which iPhone it's for")
        case .starting: String(localized: "Freeside shows up there in a moment")
        case .waiting: String(localized: "Freeside waits for you there")
        case .code: String(localized: "Settings asks you for it")
        case .paired: next ?? String(localized: "You don't have to do this again")
        }
    }

    // MARK: What to do

    private var steps: some View {
        let isWaiting = pairing.stage == .starting || pairing.stage == .waiting
        let isDone = pairing.stage == .paired
        return VStack(spacing: 0) {
            if pairing.canCreate {
                Row(icon: "settings", title: String(localized: "Open Developer Mode"), line: String(localized: "Under Privacy & Security")) { tick(isDone) }
                Row(icon: "phone", title: String(localized: "Tap Pair with Freeside"), line: String(localized: "Only while Freeside waits")) {
                    if isWaiting { ProgressView().controlSize(.small) } else { tick(isDone) }
                }
                Row(icon: "key", title: String(localized: "Type in the code"), line: String(localized: "It comes as a notification")) { tick(isDone) }
            } else {
                Row(icon: "phone", title: String(localized: "Make one on a computer"), line: String(localized: "Freeside can do it itself from iOS 27")) { EmptyView() }
                Row(icon: "folder", title: String(localized: "Pick it here"), line: String(localized: "A .plist or .mobiledevicepairing file")) { tick(isDone) }
            }
        }
        .padding(.vertical, 6)
        .pane(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Always takes its room, so nothing moves.
    private func tick(_ isOn: Bool) -> some View {
        Icon("check", size: 19).foregroundStyle(Palette.good).opacity(isOn ? 1 : 0)
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 4) {
            switch pairing.stage {
            case .idle where pairing.problem == .notAllowed:
                Pill(title: String(localized: "Open Settings"), icon: "settings", wide: true, loud: true) { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                Pill(title: String(localized: "Try again"), wide: true) { pairing.start() }.padding(.top, 4)
                QuietButton(title: String(localized: "Not now"), action: leave)
            case .idle:
                if pairing.canCreate { Pill(title: String(localized: "Create pairing file"), icon: "phone", wide: true, loud: true) { pairing.start() } }
                Pill(title: pairing.canCreate ? String(localized: "I have one already") : String(localized: "Pick pairing file"),
                     icon: "folder", wide: true, loud: !pairing.canCreate) { isPicking = true }
                    .padding(.top, 4)
                QuietButton(title: String(localized: "Not now"), action: leave)
            case .starting, .waiting, .code:
                Pill(title: String(localized: "Open Settings"), icon: "settings", wide: true, loud: true) { Pairing.openSettings() }
                QuietButton(title: String(localized: "Cancel")) { pairing.stop() }
            case .paired:
                // As high as before, so the sheet stays as it is until it goes on.
                Color.clear.frame(height: 98)
            }
        }
    }
}

/// The code to read, as big as where Apple's codes are typed in.
private struct CodeBoxes: View {
    let code: String
    let isRight: Bool
    @ScaledMetric(relativeTo: .title2) private var height: CGFloat = 58

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(code.enumerated()), id: \.offset) { _, number in
                Text(String(number)).font(.title.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .pane(in: RoundedRectangle(cornerRadius: 18, style: .continuous), strength: 0.11)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code")
        .accessibilityValue(code.map(String.init).joined(separator: " "))
    }
}

/// Only the pairing, from Account.
struct PairingSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet {
            PairingSteps(leave: { dismiss() }, then: { dismiss() }) { title, line, isProblem in
                SheetHeader(picture: .icon("phone", Palette.steel), title: title, text: line, isProblem: isProblem)
            }
        }
    }
}

/// What went wrong with the pairing, in the language on screen.
private extension Pairing.Problem {
    var words: String {
        switch self {
        case .wrongCode: String(localized: "That code wasn't right so tap Pair again")
        case .noWiFi: String(localized: "Join a Wi-Fi first and try again")
        case .notAllowed: String(localized: "Allow Local Network for Freeside first")
        case .tooSlow: String(localized: "That took too long so start again")
        case .broken: String(localized: "That didn't work so start again")
        case .unreadable: String(localized: "That file can't be opened")
        case .notPairing: String(localized: "That isn't a pairing file")
        case .withoutID: String(localized: "That file doesn't say which iPhone it's for")
        case .notSaved: String(localized: "That couldn't be saved")
        }
    }
}
