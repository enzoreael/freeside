import SwiftUI

/// One field for a password that can be shown and hidden while typing.
///
/// Do not swap a `SecureField` for a `TextField`: the keyboard closes with the first one and the whole sheet drops and comes
/// back. This stays the same field, and showing never touches the keyboard: open stays open, closed stays closed.
struct PasswordField: UIViewRepresentable {
    let prompt: String
    @Binding var text: String
    let isShown: Bool
    /// For an address instead of a password.
    var isAddress = false
    /// Opens the keyboard together with the sheet. Off when another field comes first.
    var startsTyping = true
    /// Counts up when this field should take the keyboard from another one.
    var takesOver = 0
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = StartsTyping()
        field.isFirst = startsTyping
        context.coordinator.takenOver = takesOver
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = UIColor(Palette.ink)
        field.tintColor = UIColor(Palette.ink)
        field.attributedPlaceholder = NSAttributedString(string: L(prompt), attributes: [.foregroundColor: UIColor(Palette.faint)])
        field.accessibilityLabel = L(prompt)
        field.isSecureTextEntry = !isShown
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.inlinePredictionType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        // Always a password for iOS, also while it can be read. Otherwise the bar with saved passwords comes and goes, and the
        // keyboard changes its height with every tap on Show.
        field.textContentType = isAddress ? .URL : .password
        if isAddress { field.keyboardType = .URL }
        field.keyboardAppearance = .dark
        field.returnKeyType = .done
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        if context.coordinator.takenOver != takesOver {
            context.coordinator.takenOver = takesOver
            field.becomeFirstResponder()
        }
        guard field.isSecureTextEntry == isShown else { return }
        field.isSecureTextEntry = !isShown
        if !isShown { context.coordinator.wasJustHidden = true }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: PasswordField
        var takenOver = 0

        init(_ parent: PasswordField) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        /// iOS empties a field that was just hidden with the next letter. So that one letter is put in by hand.
        var wasJustHidden = false

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString new: String) -> Bool {
            guard wasJustHidden else { return true }
            wasJustHidden = false
            let old = field.text ?? ""
            guard let place = Range(range, in: old) else { return true }
            field.text = old.replacingCharacters(in: place, with: new)
            if let spot = field.position(from: field.beginningOfDocument, offset: range.location + new.utf16.count) {
                field.selectedTextRange = field.textRange(from: spot, to: spot)
            }
            changed(field)
            return false
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.submit()
            return false
        }
    }

    /// Opens the keyboard together with the sheet.
    private final class StartsTyping: UITextField {
        var isFirst = true

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, isFirst { becomeFirstResponder() }
        }
    }
}

/// Stands at the end of a password. Always as wide as the longer word, so the field keeps its width.
struct ShowButton: View {
    @Binding var isShown: Bool

    var body: some View {
        Button { isShown.toggle() } label: {
            Text("Show").hidden().overlay(alignment: .trailing) { Text(LocalizedStringKey(isShown ? "Hide" : "Show")).fixedSize() }
                .frame(minWidth: 50, minHeight: 44, alignment: .trailing)
        }
        .font(TextStyle.line.font.weight(.semibold))
        .foregroundStyle(Palette.quiet)
        .buttonStyle(Pressable())
        .accessibilityLabel(LocalizedStringKey(isShown ? "Hide" : "Show"))
    }
}
