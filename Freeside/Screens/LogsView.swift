import SwiftUI

/// The console on a page of its own. Opens at the newest line, and nothing lies over the text.
struct LogsView: View {
    @Environment(LogStore.self) private var log
    @State private var copies = 0
    @State private var hasCopied = false
    @State private var popup: Popup?
    @State private var onlyProblems = false

    /// Warnings and errors, each under the command it belongs to.
    private var shown: [LogLine] {
        guard onlyProblems else { return log.lines }
        var kept: [LogLine] = []
        var command: LogLine?
        for line in log.lines {
            switch line.level {
            case .command: command = line
            case .warning, .error:
                if let command { kept.append(command) }
                command = nil
                kept.append(line)
            default: break
            }
        }
        return kept
    }

    private var hasProblems: Bool { log.lines.contains { $0.level == .warning || $0.level == .error } }

    var body: some View {
        ScrollView {
            LogLines(lines: shown, showsResults: true)
                .textSelection(.enabled)
                .padding(.horizontal, Metrics.margin)
                // Clear of the fades while nothing is scrolled.
                .padding(.vertical, 36)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollIndicators(.hidden)
        .fadesIntoPage(.top)
        .fadesIntoPage(.bottom)
        .background(Palette.page, ignoresSafeAreaEdges: .all)
        .overlay {
            if log.lines.isEmpty {
                Nothing(icon: "logs", title: String(localized: "Nothing here yet"),
                        text: String(localized: "Everything Freeside does shows up here"))
            } else if shown.isEmpty {
                Nothing(icon: "check", title: String(localized: "No problems"),
                        text: String(localized: "Everything went fine"),
                        button: (String(localized: "Show everything"), { withAnimation(Motion.glide) { onlyProblems = false } }))
            }
        }
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationTitle("Logs")
        .toolbarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Text("Logs").font(.title2.weight(.bold)).fixedSize().accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            if !log.lines.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { withAnimation(Motion.glide) { onlyProblems.toggle() } } label: {
                        Icon("warning").foregroundStyle(onlyProblems ? Palette.warn : Palette.ink)
                    }
                    .accessibilityLabel("Only problems")
                    .accessibilityAddTraits(onlyProblems ? .isSelected : [])
                    Button {
                        UIPasteboard.general.string = log.exportText
                        copies += 1
                    } label: { Icon(hasCopied ? "check" : "copy") }
                        .accessibilityLabel(hasCopied ? String(localized: "Copied full log") : String(localized: "Copy full log"))
                    ShareLink(item: log.exportText) { Icon("share") }.accessibilityLabel("Share full log")
                    Button {
                        popup = .clearLog { withAnimation(Motion.glide) { log.clear() } }
                    } label: { Icon("trash") }.accessibilityLabel("Clear")
                }
            }
        }
        .popup($popup)
        .sensoryFeedback(.success, trigger: copies)
        .task(id: copies) {
            guard copies > 0 else { return }
            hasCopied = true
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { hasCopied = false }
        }
    }
}

/// Log lines as text. Wrapped text hangs under the message, never under the time.
struct LogLines: View {
    let lines: [LogLine]
    var wraps = true
    /// A sign next to each command that says how it went.
    var showsResults = false

    /// The worst that happened between this command and the next one.
    private func result(of command: LogLine) -> (icon: String, color: Color, text: String)? {
        guard let start = lines.firstIndex(where: { $0.id == command.id }) else { return nil }
        let part = lines[(start + 1)...].prefix { $0.level != .command }
        if part.isEmpty { return nil }
        if part.contains(where: { $0.level == .error }) { return ("failed", Palette.fail, String(localized: "Had errors")) }
        if part.contains(where: { $0.level == .warning }) { return ("warning", Palette.warn, String(localized: "Had warnings")) }
        return ("check", Palette.good, String(localized: "Went fine"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(line.time).foregroundStyle(Palette.faint)
                    Text(line.message).foregroundStyle(line.color)
                        .fontWeight(line.level == .command ? .semibold : .regular)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if showsResults, line.level == .command, let result = result(of: line) {
                        Icon(result.icon, size: 15).foregroundStyle(result.color)
                            .alignmentGuide(.firstTextBaseline) { $0.height * 0.82 }
                            .accessibilityHidden(false).accessibilityLabel(result.text)
                    }
                }
                .lineLimit(wraps ? nil : 1)
                .font(TextStyle.mono.font)
                .padding(.top, line.level == .command && line.id != lines.first?.id ? (showsResults ? 16 : 8) : 0)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The newest lines, five to eight of them depending on the room. Older ones fade out into the page.
struct LogPreview: View {
    let lines: [LogLine]
    /// When true the preview grows into the space left on the page.
    var fill = false
    @ScaledMetric(relativeTo: .caption) private var least: CGFloat = 108
    @ScaledMetric(relativeTo: .caption) private var most: CGFloat = 172
    @State private var room: CGFloat = 0
    @State private var needed: CGFloat = 0

    private var isFull: Bool { needed > room }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: least, maxHeight: fill ? .infinity : most)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            .overlay(alignment: isFull ? .bottom : .top) {
                LogLines(lines: lines.suffix(fill ? 30 : 12), wraps: false)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { needed = $0 }
            }
            .clipped()
            .overlay(alignment: .top) {
                if isFull {
                    LinearGradient(colors: [Palette.page, Palette.page.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: room * 0.5)
                }
            }
    }
}
