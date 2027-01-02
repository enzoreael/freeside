import AVFAudio
import UIKit
import UserNotifications

/// Keeps Freeside going while somebody is in Settings. iOS would stop it after a few seconds and nothing could answer there any more.
/// It plays silence, mixed with whatever else plays, and only for as long as a pairing takes.
final class KeepAwake {
    private var engine: AVAudioEngine?
    private var task = UIBackgroundTaskIdentifier.invalid

    func start() {
        guard engine == nil else { return }
        task = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endTask() }
        let session = AVAudioSession.sharedInstance()
        let (engine, player) = (AVAudioEngine(), AVAudioPlayerNode())
        guard (try? session.setCategory(.playback, options: .mixWithOthers)) != nil, (try? session.setActive(true)) != nil,
              let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        silence.frameLength = 44_100
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        guard (try? engine.start()) != nil else { return }
        player.scheduleBuffer(silence, at: nil, options: .loops)
        player.play()
        self.engine = engine
    }

    func stop() {
        engine?.stop()
        if engine != nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        engine = nil
        endTask()
    }

    private func endTask() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

/// The code comes as a notification, because Settings is in front when it is needed.
enum CodeNote {
    private static let id = "pairing-code"

    static func ask() async { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }

    static func show(_ code: String) {
        let content = UNMutableNotificationContent()
        let (first, last) = (String(code.prefix(3)), String(code.suffix(3)))
        content.title = String(format: String(localized: "Your code is %@ %@"), first, last)
        content.body = String(localized: "Type it in to pair with Freeside")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    static func remove() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
