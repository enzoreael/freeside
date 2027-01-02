import SwiftUI

/// Every question and every problem looks like this. System alerts are not used anywhere.
///
/// One sentence about what happens, one clear button named after what it does, and a quiet way out.
struct Popup: Identifiable {
    struct Choice: Identifiable {
        enum Look { case main, danger, second }
        let title: String
        var icon: String?
        var look = Look.main
        /// Runs when the pop-up has gone, so it can open the next one or leave the page.
        var action: () -> Void = {}
        var id: String { title }
    }

    /// Asks for one text, such as a password. The first choice hands it over.
    struct Field {
        let prompt: String
        let done: String
        /// A password starts hidden. An address does not.
        var isSecret = true
        let then: (String) -> Void
    }

    let id = UUID()
    var icon = "warning"
    var color = Palette.warn
    /// About an app or a source: its picture stands there instead of the icon.
    var picture: (art: String?, name: String)?
    let title: String
    let text: String
    /// The bundle ID, when it is about an app.
    var detail: String?
    /// Numbered, for something that has to be done in another app.
    var steps: [String] = []
    var field: Field?
    var choices: [Choice] = []
    /// Nil when there is nothing to call off.
    var cancel: String? = String(localized: "Cancel")
}

extension Popup {
    static func remove(_ app: AppItem, _ action: @escaping () -> Void) -> Popup {
        Popup(
            picture: (app.shownArt, app.shownName),
            title: app.isInstalled ? String(format: String(localized: "Uninstall %@?"), app.shownName)
                : String(format: String(localized: "Delete %@?"), app.shownName),
            text: !app.isInstalled ? String(localized: "You need the IPA again if you want it back")
                : app.freesideInstalled ? String(localized: "Everything saved in the app goes too. The IPA stays in your library")
                : String(localized: "Everything saved in the app goes too"),
            detail: app.shownBundle,
            choices: [Choice(title: app.isInstalled ? String(localized: "Uninstall") : String(localized: "Delete"), icon: "trash", look: .danger, action: action)]
        )
    }

    static func remove(_ source: Source, _ action: @escaping () -> Void) -> Popup {
        Popup(
            picture: (source.art, source.name), title: String(format: String(localized: "Remove %@?"), source.name),
            text: String(localized: "Your apps stay but they won't get updates from here"),
            choices: [Choice(title: String(localized: "Remove"), icon: "trash", look: .danger, action: action)]
        )
    }

    static func restart(_ action: @escaping () -> Void) -> Popup {
        Popup(
            icon: "refresh", title: String(localized: "Restart your iPhone now?"), text: String(localized: "Save what you're doing in other apps first"),
            choices: [Choice(title: String(localized: "Restart"), action: action)], cancel: String(localized: "Not now")
        )
    }

    static func panic(_ action: @escaping () -> Void) -> Popup {
        Popup(
            color: Palette.fail, title: String(localized: "Force a panic?"),
            text: String(localized: "Your iPhone crashes on purpose and restarts. Save what you're doing in other apps first"),
            choices: [Choice(title: String(localized: "Panic"), look: .danger, action: action)]
        )
    }

    static func clearLog(_ action: @escaping () -> Void) -> Popup {
        Popup(
            icon: "logs", color: Palette.steel, title: String(localized: "Clear the log?"), text: String(localized: "Copy it first if you want to ask someone for help"),
            choices: [Choice(title: String(localized: "Clear"), icon: "trash", look: .danger, action: action)]
        )
    }

    /// The log names apps and IDs and GitHub is public, so it says so before anything leaves the phone.
    static func report(_ action: @escaping () -> Void) -> Popup {
        Popup(
            icon: "logs", color: Palette.steel, title: String(localized: "Report a problem"), text: String(localized: "Anyone can read it on GitHub"),
            steps: [
                String(localized: "Freeside copies your log and opens GitHub"),
                String(localized: "Say what you did and what went wrong"),
                String(localized: "Paste the log and take out what you don't want to share")
            ],
            choices: [Choice(title: String(localized: "Copy log and open GitHub"), icon: "github", action: action)]
        )
    }

    static func problem(_ title: String, _ text: String) -> Popup {
        Popup(title: title, text: text, choices: [Choice(title: String(localized: "OK"))], cancel: nil)
    }
}

extension View {
    func popup(_ popup: Binding<Popup?>) -> some View { modifier(ShowsPopup(popup: popup)) }
}

private struct ShowsPopup: ViewModifier {
    @Binding var popup: Popup?
    @State private var chosen: (() -> Void)?

    func body(content: Content) -> some View {
        content.sheet(item: $popup, onDismiss: {
            let action = chosen
            chosen = nil
            action?()
        }) { shown in
            PopupSheet(popup: shown) { action in
                chosen = action
                popup = nil
            }
        }
    }
}

private struct PopupSheet: View {
    let popup: Popup
    let choose: (@escaping () -> Void) -> Void
    @State private var typed = ""
    @State private var isShown = false

    var body: some View {
        FittedSheet {
            VStack(spacing: 24) {
                SheetHeader(
                    picture: popup.picture.map { .app(art: $0.art, name: $0.name) } ?? .icon(popup.icon, popup.color),
                    title: popup.title, text: popup.text, detail: popup.detail
                )

                if !popup.steps.isEmpty { steps }
                if let field = popup.field { entry(field) }

                VStack(spacing: 8) {
                    if let field = popup.field {
                        Pill(title: field.done, wide: true, loud: true) { submit(field) }
                    }
                    ForEach(popup.choices) { choice in
                        Pill(title: choice.title, icon: choice.icon, wide: true, loud: choice.look != .second,
                             tint: choice.look == .danger ? Palette.fail : Palette.ink) { choose(choice.action) }
                    }
                    if let cancel = popup.cancel { QuietButton(title: cancel) { choose {} } }
                }
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(popup.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)").font(.body.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.steel)
                    Text(step).style(.row).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softBox()
    }

    private func entry(_ field: Popup.Field) -> some View {
        HStack(spacing: 8) {
            PasswordField(prompt: field.prompt, text: $typed, isShown: isShown || !field.isSecret, isAddress: !field.isSecret) { submit(field) }
            // Exported passwords are long and random, so it helps to see them.
            if field.isSecret { ShowButton(isShown: $isShown) }
        }
        .padding(.leading, 18)
        .padding(.trailing, 18)
        .frame(minHeight: 52)
        .pane(in: Capsule())
    }

    private func submit(_ field: Popup.Field) {
        let text = typed
        choose { field.then(text) }
    }
}
