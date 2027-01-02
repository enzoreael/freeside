import SwiftUI

/// The servers that help with signing in to Apple. Nobody has to come here, it works by itself.
struct ServersPage: View {
    private let servers = SignInServers.shared
    @State private var popup: Popup?
    @State private var gone: Gone?
    @State private var checks = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(servers.hasPhone ? "Your iPhone signs in to Apple by itself. If that doesn't work one of these servers helps. They never get your email or password"
                : "Apple only lets real devices sign in and these servers help with that. They never get your email or password")
                .style(.line, Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)

            GroupCard {
                Button { choose(nil) } label: {
                    Row(icon: servers.hasPhone ? "phone" : "server", iconColor: servers.chosen == nil ? Palette.steel : Palette.quiet,
                        title: servers.hasPhone ? "This iPhone goes first" : "Freeside picks one", line: "Best for almost everyone") {
                        tick(servers.chosen == nil)
                    }
                }
                .buttonStyle(Pressable())
                .accessibilityAddTraits(servers.chosen == nil ? .isSelected : [])
            }

            GroupCard(title: "Or start with a server") {
                ForEach(servers.all) { server in row(server) }
                Button { popup = ask } label: { Row(icon: "plus", title: "Add your own") { EmptyView() } }.buttonStyle(Pressable())
            }

            QuietButton(title: "Check them again", icon: "refresh") { checks += 1 }
        }
        .animation(Motion.glide, value: servers.chosen)
        .animation(Motion.glide, value: servers.health)
        .animation(Motion.glide, value: servers.mine)
        .padding(.top, 4)
        .page("Sign-in servers")
        .popup($popup)
        .undoBar(gone) { gone = nil }
        .task(id: checks) { await servers.check() }
    }

    private func row(_ server: SignInServer) -> some View {
        let isFirst = servers.chosen == server.id
        return HStack(spacing: 0) {
            Button { choose(server.id) } label: {
                Row(icon: "server", iconColor: isFirst ? Palette.steel : Palette.quiet, title: server.name,
                    line: server.isMine ? "Yours" : server.host) {
                    HStack(spacing: 10) {
                        health(server)
                        tick(isFirst)
                    }
                }
            }
            .buttonStyle(Pressable())
            .accessibilityAddTraits(isFirst ? .isSelected : [])
            if server.isMine {
                Button { remove(server) } label: { Icon("trash", size: 20).foregroundStyle(Palette.quiet).frame(width: 44, height: 44) }
                    .buttonStyle(Pressable())
                    .padding(.trailing, 6)
                    .accessibilityLabel(L("Remove %@", server.name))
            }
        }
    }

    /// Words, not milliseconds.
    @ViewBuilder private func health(_ server: SignInServer) -> some View {
        switch servers.health[server.id] {
        case .checking, nil: ProgressView().controlSize(.small)
        case .works(let ms): Text(LocalizedStringKey(ms < 400 ? "Fast" : "Works")).style(.line, Palette.good)
        case .silent: Text("No answer").style(.line, Palette.warn)
        }
    }

    /// Always takes its room, so the words next to it never move.
    private func tick(_ isOn: Bool) -> some View {
        Icon("check", size: 20).foregroundStyle(Palette.steel).opacity(isOn ? 1 : 0)
    }

    private func choose(_ id: SignInServer.ID?) { servers.chosen = id }

    private func remove(_ server: SignInServer) {
        let wasChosen = servers.chosen == server.id
        servers.remove(server)
        gone = Gone(text: L("%@ is gone", server.name)) { servers.bringBack(server, wasChosen: wasChosen) }
    }

    private var ask: Popup {
        Popup(
            icon: "server", color: Palette.steel, title: "Add your own server", text: "It goes first and the others stay as backup",
            field: .init(prompt: "ani.example.com", done: "Add server", isSecret: false) { text in
                do throws(SignInServers.AddProblem) {
                    gone = Gone(text: L("%@ goes first now", try servers.add(text).name), isGood: true)
                } catch {
                    popup = switch error {
                    case .notAnAddress: .problem("That address doesn't work", "It looks like ani.example.com and needs https")
                    case .known: .problem("It's in the list already", "Tap it and it goes first")
                    }
                }
            }
        )
    }
}
