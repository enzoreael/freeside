import SwiftUI

/// A small reminder on launch when a newer Freeside is out.
struct UpdateSheet: View {
    @Environment(AppUpdate.self) private var updates
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        FittedSheet {
            VStack(spacing: 24) {
                SheetHeader(picture: .app(art: "asset:freeside", name: "Freeside"), title: L("Freeside %@ is out", updates.latestVersion),
                            text: "Get the newest one from GitHub")
                VersionChange(old: updates.currentVersion, new: updates.latestVersion)
                VStack(spacing: 8) {
                    Pill(title: "See what's new", icon: "github", wide: true, loud: true) {
                        openURL(updates.releaseURL)
                        dismiss()
                    }
                    QuietButton(title: "Later") { dismiss() }
                }
            }
        }
    }
}
