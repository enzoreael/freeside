import Foundation

/// Sources that come with Freeside, so nobody starts with an empty page. Every one is run by the people who make the apps,
/// or by the AltStore and SideStore teams. Whatever is removed stays removed.
///
/// Before adding one: it answers, its downloads work, and it only has apps that may be shared.
/// AltStore keeps a list of sources it trusts: https://cdn.altstore.io/file/altstore/altstore/trustedsources.json
struct Starter: Identifiable {
    let name: String
    let line: String
    let address: String
    /// On the page from the first launch. The others are only suggested in Add a source.
    var isIncluded = true

    var id: String { address }

    static let all = [
        Starter(name: "AltStore", line: String(localized: "Delta and Clip"), address: "https://apps.altstore.io"),
        Starter(name: "SideStore Team Picks", line: String(localized: "Emulators and tools"), address: "https://community-apps.sidestore.io/sidecommunity.json"),
        Starter(name: "UTM Repository", line: String(localized: "Windows and Linux on your iPhone"), address: "https://alt.getutm.app"),
        Starter(name: "Provenance Emulator", line: String(localized: "Classic consoles in one app"), address: "https://provenance-emu.com/apps.json"),
        Starter(name: "OatmealDome's AltStore Source", line: String(localized: "GameCube and Wii games"), address: "https://altstore.oatmealdome.me"),
        Starter(name: "crystall1ne.dev", line: String(localized: "Minecraft Java Edition"), address: "https://alt.crystall1ne.dev", isIncluded: false),
        Starter(name: "iTorrent Source", line: String(localized: "A torrent app"), address: "https://xitrix.github.io/iTorrent/AltStore.json", isIncluded: false),
        Starter(name: "iSH", line: String(localized: "A Linux shell"), address: "https://ish.app/altstore.json", isIncluded: false)
    ]

    /// Stands in until it was read for the first time.
    var source: Source { Source(address: address, name: name, apps: [], readAt: .distantPast) }
}
