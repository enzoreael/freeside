import SwiftUI

/// Explains one option: what it does, when it helps, and what to keep in mind. Each is one short sentence.
struct OptionInfo: Identifiable {
    /// An ID before or after, shown in full, because that is what people compare.
    struct Line: Identifiable {
        let label: String
        let value: String
        var color: Color = Palette.quiet
        var id: String { label }
    }

    let icon: String
    let title: String
    let text: String
    var lines: [Line] = []
    /// "Turn it on if ..."
    var helps: String?
    var mind: String?
    var id: String { title }
}

/// The sheet behind an info button. The option can be switched right here, so nobody has to find it again.
struct InfoSheet: View {
    let info: OptionInfo
    /// Nil where there is nothing to switch.
    var isOn: Binding<Bool>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet {
            VStack(spacing: 22) {
                SheetHeader(picture: .icon(info.icon, Palette.steel), title: info.title, text: info.text)

                if !info.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(info.lines) { line in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.label).font(.footnote).foregroundStyle(Palette.faint)
                                // Breaks after a dot, never with a dash that is not part of the ID.
                                Text(line.value.replacing(".", with: ".\u{200B}")).font(.subheadline.monospaced()).foregroundStyle(line.color)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(line.label)
                            .accessibilityValue(line.value)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .softBox()
                }

                if info.helps != nil || info.mind != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        if let helps = info.helps { point("check", Palette.good, helps) }
                        if let mind = info.mind { point("warning", Palette.warn, mind) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }

                VStack(spacing: 4) {
                    if let isOn {
                        let title = isOn.wrappedValue ? String(localized: "Turn off") : String(localized: "Turn on")
                        Pill(title: title, wide: true, loud: !isOn.wrappedValue) {
                            isOn.wrappedValue.toggle()
                            dismiss()
                        }
                        QuietButton(title: String(localized: "Close")) { dismiss() }
                    } else {
                        Pill(title: String(localized: "Got it"), wide: true, loud: true) { dismiss() }
                    }
                }
            }
        }
    }

    private func point(_ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(icon, size: 19).foregroundStyle(color).padding(.top, 1)
            Text(text).style(.line, Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
