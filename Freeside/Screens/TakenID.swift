import SwiftUI

/// iOS only lets an app replace another one when both were signed by the same person. That is clear before anything starts, so nothing starts.
extension AppLibrary {
    /// The app on the phone that is in the way.
    func blocker(of app: AppItem) -> AppItem? {
        installed.first { $0.isFromElsewhere && ($0.installedBundle ?? $0.bundle) == app.shownBundle }
    }

    /// The same app with an ID that nobody has: "com.spotify.client.2". It gets a number in its name too, to tell them apart.
    func asSecond(_ app: AppItem) -> AppItem {
        let taken = Set(installed.map { $0.installedBundle ?? $0.bundle })
        let number = (2...).first { !taken.contains("\(app.bundle).\($0)") } ?? 2
        var copy = app
        copy.options.bundle = "\(app.bundle).\(number)"
        // The profile belongs to the ID that is taken.
        (copy.options.matchesProfileAppID, copy.options.profileAppID) = (false, "")
        if copy.options.name.isEmpty { copy.options.name = "\(app.name) \(number)" }
        return copy
    }
}

/// The app is there already, but installed with another certificate, so iOS does not update it by itself.
/// For whoever taps Install or Update it is an update all the same. This one removes the old copy on the way, and says what that means.
struct TakenID: View {
    let app: AppItem
    let blocker: AppItem
    /// An IPA that just came in. Its options are one tap away then, as for every other one.
    var openOptions: (() -> Void)?
    let addSecond: () -> Void
    let replace: () -> Void
    let cancel: () -> Void
    @Environment(AppLibrary.self) private var library

    /// Nearly always. Only with a Bundle ID that was typed in it can be another app.
    private var isSameApp: Bool { blocker.id == app.id || blocker.bundle == app.bundle }

    var body: some View {
        let name = blocker.shownName
        VStack(spacing: 22) {
            RunHeader(title: isSameApp ? L("Update %@?", name) : L("Replace %@?", name),
                      line: isSameApp ? "You installed it with another certificate" : "It has the same Bundle ID", detail: app.shownBundle) {
                RunEmblem(art: app.shownArt, name: app.shownName, pace: .empty, state: .running)
            }
            if isSameApp, let new = app.update, new != app.version { VersionChange(old: app.version, new: new) }
            Note(icon: "info", color: Palette.steel, text: L("Freeside keeps the data in %@", name), more: "It backs up the old copy, replaces it and puts everything back")
                .softBox()
            VStack(spacing: 4) {
                Pill(title: isSameApp ? L("Update %@", name) : L("Replace %@", name), icon: "update", wide: true, loud: true, action: replace)
                Group {
                    if let openOptions { Pill(title: "Install options", icon: "options", wide: true, action: openOptions) }
                    else { Pill(title: "Keep both", icon: "copy", wide: true, action: addSecond) }
                }
                .padding(.top, 4)
                QuietButton(title: openOptions == nil ? "Cancel" : "Later", action: cancel)
            }
        }
    }
}
