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
            header(title, pairing.problem?.rawValue ?? line, pairing.problem != nil)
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
        .documentImporter(isPresented: $isPicking, allowedContentTypes: [.propertyList, .xml, .data]) { result in
            if case .success(let url) = result {
                defer { AppLibrary.removeIfTemporary(url) }
                pairing.add(url)
            }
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
        case .idle: pairing.canCreate ? "Pair your iPhone once" : "Add a pairing file"
        case .starting, .waiting: "Now go to Settings"
        case .code: "Type in this code"
        case .paired: "Your iPhone is paired"
        }
    }

    private var line: String {
        switch pairing.stage {
        case .idle: "Apple needs to know which iPhone it's for"
        case .starting: "Freeside shows up there in a moment"
        case .waiting: "Freeside waits for you there"
        case .code: "Settings asks you for it"
        case .paired: next ?? "You don't have to do this again"
        }
    }

    // MARK: What to do

    private var steps: some View {
        let isWaiting = pairing.stage == .starting || pairing.stage == .waiting
        let isDone = pairing.stage == .paired
        return VStack(spacing: 0) {
            if pairing.canCreate {
                Row(icon: "settings", title: "Open Developer Mode", line: "Under Privacy & Security") { tick(isDone) }
                Row(icon: "phone", title: "Tap Pair with Freeside", line: "Only while Freeside waits") {
                    if isWaiting { ProgressView().controlSize(.small) } else { tick(isDone) }
                }
                Row(icon: "key", title: "Type in the code", line: "It comes as a notification") { tick(isDone) }
            } else {
                Row(icon: "phone", title: "Make one on a computer", line: "Freeside can do it itself from iOS 27") { EmptyView() }
                Row(icon: "folder", title: "Pick it here", line: "A .plist or .mobiledevicepairing file") { tick(isDone) }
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
                Pill(title: "Open Settings", icon: "settings", wide: true, loud: true) { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                Pill(title: "Try again", wide: true) { pairing.start() }.padding(.top, 4)
                QuietButton(title: "Not now", action: leave)
            case .idle:
                if pairing.canCreate { Pill(title: "Create pairing file", icon: "phone", wide: true, loud: true) { pairing.start() } }
                Pill(title: pairing.canCreate ? "I have one already" : "Pick pairing file", icon: "folder", wide: true, loud: !pairing.canCreate) { isPicking = true }
                    .padding(.top, 4)
                QuietButton(title: "Not now", action: leave)
            case .starting, .waiting, .code:
                Pill(title: "Open Settings", icon: "settings", wide: true, loud: true) { Pairing.openSettings() }
                QuietButton(title: "Cancel") { pairing.stop() }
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
