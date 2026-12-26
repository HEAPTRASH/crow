import CrowCore
import SafariServices
import SwiftUI

/// Turns on Crow's ad blocker in Safari. The blocker itself is uBlock Origin Lite, in CrowBlocker.
struct AdsView: View {
    enum Status { case looking, on, off, unseen, oldSafari }
    static let id = "org.crowapp.Crow.Blocker"
    @Environment(Crow.self) private var crow
    @State var status = Status.looking
    /// True for the public download. Safari only keeps extensions on when their maker pays Apple.
    @State var isTemporary = !AdsView.isVouchedFor
    @State private var wantsIt = false
    private static let isVouchedFor: Bool = if case .developer = Signer(of: Bundle.main.bundlePath) { true } else { false }
    private var rival: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.raymondhill.uBlock-Origin-Lite") != nil }

    var body: some View {
        content.besideCrow().task { await look() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await look() } }
    }
    @ViewBuilder private var content: some View {
        switch status {
        case .looking: title("Block ads"); ProgressView().controlSize(.small)
        case .oldSafari: title("Block ads"); words("This needs Safari 18.6 or newer. Update macOS first, then come back.")
        case .on:
            title("Ads blocked"); words("Crow Ad Blocker is on in Safari. If a page breaks, click its button next to the address bar to turn it off there.")
            Button("Open Safari settings") { open() }.buttonStyle(Pill())
            if rival { words("You also have uBlock Origin Lite. Turn one of them off, because two blockers can break pages.") }
            small
        case .unseen: title("Block ads"); words("Safari doesn’t know Crow’s blocker yet. Move Crow to your Applications folder, open it again and come back.")
        case .off:
            if isTemporary, !wantsIt {
                title("Block ads"); words("Safari turns an extension off each time it quits, unless its maker pays Apple. Crow’s doesn’t. uBlock Origin Lite is the same blocker. It’s free, and it stays on.")
                Button(rival ? "Open uBlock Origin Lite" : "Get uBlock Origin Lite") { openRival() }.buttonStyle(Pill(primary: true))
                Button("Use Crow’s anyway") { wantsIt = true }.buttonStyle(Pill())
            } else {
                title("Block ads"); words(steps)
                Button("Open Safari settings") { open() }.buttonStyle(Pill(primary: true))
                if rival { words("You already have uBlock Origin Lite, which does the same. Use one of them, because two blockers can break pages.") }
                small
            }
        }
    }
    private var steps: String {
        if isTemporary { return "In Safari’s settings, open Advanced and turn on features for web developers. Under Developer, allow unsigned extensions. Then tick Crow Ad Blocker under Extensions. You’ll have to do this again each time Safari quits." }
        return "Hides ads and stops trackers in Safari. Tick Crow Ad Blocker in Safari’s settings, then allow it on every website."
    }
    private var small: some View {
        Text("Based on uBlock Origin Lite by Raymond Hill. New block lists come with new versions of Crow.").font(.crow(14)).foregroundStyle(Color.quiet).frame(maxWidth: 400, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    private func look() async {
        let version = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        guard version.compare("18.6", options: .numeric) != .orderedAscending else { status = .oldSafari; return }
        do { status = try await SFSafariExtensionManager.stateOfSafariExtension(withIdentifier: Self.id).isEnabled ? .on : .off } catch { status = .unseen }
    }
    private func open() {
        Task { do { try await SFSafariApplication.showPreferencesForExtension(withIdentifier: Self.id) } catch { crow.problem = "Safari doesn’t know Crow’s blocker yet. Move Crow to your Applications folder and open it again." } }
    }
    private func openRival() {
        NSWorkspace.shared.open(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.raymondhill.uBlock-Origin-Lite") ?? URL(string: "https://apps.apple.com/app/ublock-origin-lite/id6745342698")!)
    }
}
