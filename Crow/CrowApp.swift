import CrowCore
import SwiftUI

@main enum Start {
    static func main() {
        // `sudo` asks its helper with one argument. Only what Homebrew starts for Crow carries this name
        if let what = ProcessInfo.processInfo.environment["HOMEBREW_CROW_ASKS"], CommandLine.arguments.count == 2 { PasswordWindow.ask(for: what) }
        CrowApp.main()
    }
}

struct CrowApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Crow", id: "main") {
            MainView().environment(delegate.lookout).environment(delegate.lookout.crow).environment(delegate.tidy).environment(delegate.brewery)
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1040, height: 680)

        MenuBarExtra {
            MenuPanel().environment(delegate.lookout).environment(delegate.lookout.crow).environment(delegate.brewery)
        } label: {
            Image(delegate.lookout.menuIcon).accessibilityLabel("Crow")
        }
        .menuBarExtraStyle(.window)

        Settings { SettingsView().environment(delegate.lookout) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let lookout = Lookout(), tidy = Tidy(), brewery = Brewery(find: { [helper = Bundle.main.executableURL] in Brew.find(helper: helper) })
    func applicationDidFinishLaunching(_: Notification) {
        DiskImage.cleanUp(); lookout.start()
        brewery.onArrival = { [lookout] files in Task { await lookout.crow.arrived(files) } }
        brewery.onProblem = { [lookout] in lookout.crow.complain($0) }
    }
    func applicationDidBecomeActive(_: Notification) { lookout.start() }
    // closing the window leaves Crow on watch in the menu bar
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    /// A paused program would stay frozen with nobody left to explain it, so ask first. Never hold up a restart.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        let isLoggingOut = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        guard lookout.crow.isHolding, !isLoggingOut else { return whenHomebrewIsDone() }
        let question = NSAlert(); question.alertStyle = .warning
        question.messageText = "Crow paused a program"
        question.informativeText = "If you quit now, it carries on with whatever it was doing. Open Crow to see what it is or stop it."
        question.addButton(withTitle: "Open Crow"); question.addButton(withTitle: "Let it run and quit")
        NSApp.activate()
        if question.runModal() == .alertSecondButtonReturn { lookout.crow.letGo(); return whenHomebrewIsDone() }
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
        return .terminateCancel
    }
    private func whenHomebrewIsDone() -> NSApplication.TerminateReply {
        if brewery.queue.isEmpty { return .terminateNow }
        Task { await brewery.finishUp(); NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
