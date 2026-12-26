import CrowCore
import SwiftUI

@main struct CrowApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Crow", id: "main") {
            MainView().environment(delegate.lookout).environment(delegate.lookout.crow).environment(delegate.tidy)
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1040, height: 680)

        MenuBarExtra {
            MenuPanel().environment(delegate.lookout).environment(delegate.lookout.crow)
        } label: {
            Image(delegate.lookout.menuIcon).accessibilityLabel("Crow")
        }
        .menuBarExtraStyle(.window)

        Settings { SettingsView().environment(delegate.lookout) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let lookout = Lookout(), tidy = Tidy()
    func applicationDidFinishLaunching(_: Notification) { DiskImage.cleanUp(); lookout.start() }
    func applicationDidBecomeActive(_: Notification) { lookout.start() }
    // closing the window leaves Crow on watch in the menu bar
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    /// A paused program would stay frozen with nobody left to explain it, so ask first. Never hold up a restart.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        let isLoggingOut = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        guard lookout.crow.isHolding, !isLoggingOut else { return .terminateNow }
        let question = NSAlert(); question.alertStyle = .warning
        question.messageText = "Crow paused a program"
        question.informativeText = "If you quit now, it carries on with whatever it was doing. Open Crow to see what it is or stop it."
        question.addButton(withTitle: "Open Crow"); question.addButton(withTitle: "Let it run and quit")
        NSApp.activate()
        if question.runModal() == .alertSecondButtonReturn { lookout.crow.letGo(); return .terminateNow }
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
        return .terminateCancel
    }
}
