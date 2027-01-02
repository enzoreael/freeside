import SwiftUI

/// Paste an address, look at what is there, then add it.
struct AddSourceSheet: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(AppLibrary.self) private var apps
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var found: Source?
    @State private var problem: String?
    @State private var reading: Task<Void, Never>?
    @FocusState private var isTyping: Bool

    /// A few good ones that are not here yet.
    private var suggestions: [Starter] {
        Array(Starter.all.filter { starter in !library.sources.contains { $0.address == starter.address } }.prefix(3))
    }

    private var isReading: Bool { reading != nil }

    var body: some View {
        FittedSheet {
            VStack(spacing: 20) {
                if found == nil { SheetHeader(title: String(localized: "Add a source"), text: problem ?? String(localized: "Paste its link here"), isProblem: problem != nil) }
                if let found { preview(found) } else { entry }
            }
        }
        .onAppear { isTyping = true }
        .onDisappear(perform: stop)
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("", text: $address, prompt: Text("Source link").foregroundStyle(Palette.faint))
                    .style(.row)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.go)
                    .focused($isTyping)
                    .onSubmit(look)
                    .onChange(of: address) { stop() }
                if address.isEmpty {
                    PasteButton(payloadType: String.self) { address = $0.first ?? "" }
                        .labelStyle(.titleOnly)
                        .buttonBorderShape(.capsule)
                        .tint(Palette.raised)
                } else {
                    Button { address = "" } label: { Icon("close", size: 18).foregroundStyle(Palette.quiet).frame(width: 44, height: 44) }
                        .buttonStyle(Pressable())
                        .accessibilityLabel("Clear")
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .frame(minHeight: 52)
            .pane(in: Capsule())

            // Stays while something is typed. Going away it would make the sheet jump with the first letter.
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Good ones to add").style(.label, Palette.quiet).padding(.leading, 18).padding(.top, 6)
                    ForEach(suggestions) { suggestion in
                        Button {
                            address = suggestion.address
                            // After the change above has cleared what was there.
                            Task { look() }
                        } label: {
                            Row(title: suggestion.name, line: suggestion.line) { Icon("plus", size: 20).foregroundStyle(Palette.quiet) }
                        }
                        .buttonStyle(Pressable())
                    }
                }
                .disabled(isReading)
            }

            Pill(title: isReading ? String(localized: "Checking") : String(localized: "Continue"), wide: true, loud: true, action: look)
                .disabled(address.isEmpty || isReading)
                .padding(.top, 4)
        }
    }

    private func preview(_ source: Source) -> some View {
        VStack(spacing: 22) {
            SheetHeader(picture: .app(art: source.art, name: source.name), title: String(format: String(localized: "Add %@?"), source.name),
                        text: source.count)
            if faces(source).count > 1 {
                HStack(spacing: 10) {
                    ForEach(Array(faces(source).enumerated()), id: \.offset) { Artwork(art: $0.element.art, name: $0.element.name, size: 44) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Note(icon: "warning", color: Palette.warn, text: String(localized: "Only add sources you trust"),
                 more: String(localized: "Apple doesn't check these apps"))
                .softBox()
            VStack(spacing: 4) {
                Pill(title: String(localized: "Add source"), wide: true, loud: true) {
                    library.add(source)
                    apps.checkSourceUpdates(library.sources)
                    dismiss()
                }
                QuietButton(title: String(localized: "Back")) { found = nil }
            }
        }
    }

    /// A few of its apps. The same picture never stands there twice, such as for a beta.
    private func faces(_ source: Source) -> [SourceApp] {
        var seen: Set<String> = []
        return Array(source.apps.filter { seen.insert($0.art ?? $0.id).inserted }.prefix(6))
    }

    private func look() {
        guard !isReading, !address.isEmpty else { return }
        problem = nil
        let asked = address
        reading = Task {
            let result = await Result { try await library.look(at: asked) }
            // The address changed or the sheet closed while this was read.
            guard !Task.isCancelled else { return }
            reading = nil
            switch result {
            case .success(let source):
                isTyping = false
                found = source
            case .failure(let error):
                problem = error.localizedDescription
            }
        }
    }

    private func stop() {
        reading?.cancel()
        reading = nil
        problem = nil
    }
}

private extension Result where Failure == any Error {
    init(_ work: () async throws -> Success) async {
        do { self = .success(try await work()) } catch { self = .failure(error) }
    }
}
