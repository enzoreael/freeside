import SwiftUI
import UIKit

struct LogLine: Identifiable {
    enum Level { case command, debug, info, warning, error }
    let id = UUID()
    var time: String
    var level: Level
    var message: String

    var color: Color {
        switch level {
        case .command: Palette.steel
        case .debug: Palette.faint
        case .info: Palette.ink
        case .warning: Palette.warn
        case .error: Palette.fail
        }
    }
}

@Observable
final class LogStore {
    private(set) var lines: [LogLine] = []
    private var captureStarted = false
    private let limit = 2500
    private static let maxLogBytes = 2 * 1024 * 1024

    init(lines: [LogLine] = []) { self.lines = lines }

    var text: String { lines.map { "\($0.time) \($0.message)" }.joined(separator: "\n") }

    /// Full log for Copy and Share in every build, with a small device and
    /// version header so a shared log is useful on its own. Includes the
    /// persistent engine log from earlier launches, not only this session.
    var exportText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        let machine = String(cString: lara_profile_current_machine())
        let iosBuild = String(cString: lara_profile_current_build())
        var header = "Freeside \(short) (\(build))\n"
        header += "iOS \(UIDevice.current.systemVersion) (\(iosBuild)) · \(machine)\n"
        let profile = DeviceService.signingProfileAppID()
        if !profile.isEmpty { header += "Profile App ID: \(profile)\n" }
        header += "--- log ---\n"
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let file = docs?.appendingPathComponent("freeside.log")
        let full = file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let cleaned = (full.isEmpty ? text : full)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !LogStore.isNoise(String($0)) }
            .joined(separator: "\n")
        return header + cleaned
    }

    func startCapture() {
        guard !captureStarted else { return }
        captureStarted = true
        ConsoleCapture.shared.setHandler { [weak self] line in
            Task { @MainActor in self?.addEngine(line) }
        }
        ConsoleCapture.shared.start()
    }

    /// Old debug chatter that only made copied logs harder to read.
    nonisolated static func isNoise(_ line: String) -> Bool {
        if line.contains("iPhone ID not known yet") || line.contains("iPhone ID ready for profiles")
            || line.contains("iPhone ID still not known") { return true }
        let body = line.drop(while: { $0.isNumber || $0 == ":" })
        return body.hasPrefix(" sign in: ") || body.hasPrefix("sign in: ")
    }

    func add(_ message: String, _ level: LogLine.Level = .info) {
        guard !Self.isNoise(message) else { return }
        append(time: Self.now(), level: level, message: message)
    }

    /// Adds a line printed by the local engine, classifying it for the console.
    func addEngine(_ message: String) {
        guard !Self.isNoise(message) else { return }
        append(time: Self.now(), level: Self.classify(message), message: message)
    }

    /// Clears the console and the persistent log shared by Copy and Share.
    func clear() {
        lines = []
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: docs.appendingPathComponent("freeside.log"))
        }
    }

    private func append(time: String, level: LogLine.Level, message: String) {
        lines.append(LogLine(time: time, level: level, message: message))
        if lines.count > limit {
            lines.removeFirst(lines.count - limit)
        }
        // Mirror the in-app console to Documents/freeside.log so shared support
        // logs include installation errors and the exact engine output.
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = docs.appendingPathComponent("freeside.log")
        let text = "\(time) \(message)\n"
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            let size = (try? handle.seekToEnd()) ?? 0
            if size + UInt64(data.count) > UInt64(Self.maxLogBytes) {
                try? handle.close()
                if let existing = try? Data(contentsOf: url) {
                    var combined = existing
                    combined.append(data)
                    let keep = Self.maxLogBytes / 2
                    if combined.count > keep {
                        var start = combined.count - keep
                        if let nl = combined[start...].firstIndex(of: 0x0A), nl + 1 < combined.count {
                            start = nl + 1
                        }
                        combined = Data(combined[start...])
                    }
                    try? combined.write(to: url, options: .atomic)
                } else {
                    try? data.write(to: url, options: .atomic)
                }
            } else {
                try? handle.write(contentsOf: data)
                try? handle.close()
            }
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func now() -> String {
        Date.now.formatted(.verbatim(
            "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
            timeZone: .current, calendar: .current
        ))
    }

    private static func classify(_ message: String) -> LogLine.Level {
        let lower = message.lowercased()
        if message.hasPrefix("$ ") { return .command }
        if lower.contains("fail") || lower.contains("error") || lower.contains("abort") ||
            lower.contains("mismatch") || lower.contains("unexpected") || lower.contains("panic") {
            return .error
        }
        if lower.contains("warn") || lower.contains("retry") || lower.contains("retrying") ||
            lower.contains("timeout") || lower.contains("skip") {
            return .warning
        }
        if message.hasPrefix("(") || lower.contains("====") { return .debug }
        return .info
    }
}
