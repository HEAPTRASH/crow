import AppKit
import CrowCore
import UserNotifications

/// Connects Crow to the Mac: permission, watched folders, the weekly scan and notifications.
@Observable final class Lookout: NSObject, UNUserNotificationCenterDelegate {
    let crow: Crow
    private(set) var bugListDate: Date?
    private(set) var hasAccess = false
    @ObservationIgnored private var pulse: Task<Void, Never>?
    @ObservationIgnored private var watches: [FolderWatch] = []
    @ObservationIgnored private let weekly = NSBackgroundActivityScheduler(identifier: "org.crowapp.Crow.weekly")
    @ObservationIgnored private let updates = NSBackgroundActivityScheduler(identifier: "org.crowapp.Crow.updates")
    /// Why the last download failed, if it did.
    private(set) var updateProblem: String?
    private(set) var lastUpdateCheck: Date?

    static let watched: [URL] = [.downloadsDirectory, .desktopDirectory, .libraryDirectory.appending(path: "Mail"), .libraryDirectory.appending(path: "Containers/com.apple.mail/Data/Library/Mail Downloads")]
    static let everything: [URL] = [.homeDirectory, URL(filePath: "/Applications"), URL(filePath: "/Library"), URL(filePath: "/Users/Shared"), URL(filePath: "/private/tmp")]

    override init() {
        var quarantine = Quarantine(folder: .applicationSupportDirectory.appending(path: "Crow/Quarantine"))
        quarantine.asAdmin = { command in try MainActor.assumeIsolated { try Lookout.runAsAdmin(command) } }
        let rules = Self.newestRules()
        crow = Crow(scanner: rules.files, behaviour: rules.behaviour, fine: rules.fine, quarantine: quarantine, defaults: .standard)
        bugListDate = rules.date
    }

    private static let feed = Feed(bundled: Bundle.main.url(forResource: "bugs", withExtension: "crow"), saved: .applicationSupportDirectory.appending(path: "Crow/bugs.crow"),
                                   source: URL(string: "https://github.com/HEAPTRASH/crow/releases/download/bug-list/bugs.crow")!)

    private static func newestRules() -> (files: MalwareScanner?, behaviour: MalwareScanner?, fine: Set<String>, date: Date?) {
        let apple = MalwareScanner.appleRules(), own = feed.newest()
        // without Apple's list there's too little left to call a scan
        let files = apple.isEmpty ? nil : try? MalwareScanner(rules: apple + (own.map { [$0.files] } ?? []))
        return (files, own.flatMap { try? MalwareScanner(rules: [$0.behaviour]) }, own?.fine ?? [], [MalwareScanner.appleRulesDate, own?.date].compactMap { $0 }.max())
    }
    /// macOS updates Apple's list on its own, often while Crow is running.
    private func reloadRules(isNew: Bool = false) {
        let newest = Self.newestRules()
        // the date is that of the newer list, so it can stay the same when the other one changes
        guard isNew || newest.date != bugListDate, let files = newest.files else { return }
        crow.load(files, behaviour: newest.behaviour, fine: newest.fine); bugListDate = newest.date
    }
    func updateRules() async {
        do { if try await Self.feed.update() != nil { reloadRules(isNew: true) }; updateProblem = nil } catch { updateProblem = error.localizedDescription }
        lastUpdateCheck = .now
    }

    /// Fills in a report in the browser. The user reads it, then sends it or doesn't.
    func report(_ link: @escaping @Sendable (_ version: String) throws -> URL) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        Task {
            do { NSWorkspace.shared.open(try await Task.detached { try link(version) }.value) } catch { crow.problem = "Crow couldn’t fill in the report. \(error.localizedDescription)" }
        }
    }

    private static func runAsAdmin(_ command: String) throws {
        let text = command.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
        var problem: NSDictionary?
        NSAppleScript(source: "do shell script \"\(text)\" with prompt \"This file is protected, so Crow needs an administrator.\" with administrator privileges")?.executeAndReturnError(&problem)
        guard let problem else { return }
        if problem[NSAppleScript.errorNumber] as? Int == -128 { throw CocoaError(.userCancelled) }
        throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: problem[NSAppleScript.errorMessage] as? String ?? "macOS refused."])
    }

    var face: Crow.Face { crow.face(allowed: hasAccess) }
    /// Set by the page that lists what Crow caught, so there's no notification about something on screen.
    @ObservationIgnored var homeIsShowing = false
    var menuIcon: String {
        switch face { case .asleep: "menu-sleeping"; case .watching: "menu-watching"; case .scanning: "menu-scanning"; case .caught: "menu-bug" }
    }
    func scanEverything() { crow.scan(Self.everything, full: true) }

    /// Safe to call again: it only starts once, as soon as there's permission.
    func start() {
        hasAccess = DiskAccess.isOn()
        crow.forgetMissing(); reloadRules()
        Task { await startupChanged(scan: false) }
        // macOS sends no notice when a program starts or begins listening, so take a quick look every two seconds
        if pulse == nil { pulse = Task { [weak self] in
            // without this, App Nap stretches the two seconds into minutes; the Mac itself may still sleep
            let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching for malware")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            while !Task.isCancelled {
                await self?.lookAround()
                try? await Task.sleep(for: .seconds(2), tolerance: .seconds(1))
            }
        } }
        if updates.interval != 4 * 3600 {
            updates.interval = 4 * 3600; updates.repeats = true
            updates.schedule { [weak self] done in Task { @MainActor in await self?.updateRules(); done(.finished) } }
            Task { await updateRules() }
        }
        guard hasAccess, watches.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        crow.onCatch = { [weak self] threats in
            if self?.isInView == false { self?.notify(threats.count == 1 ? "Crow caught a bug" : "Crow caught \(threats.count) bugs", threats.map { "\($0.file.lastPathComponent): \($0.name)" }.joined(separator: "\n")) }
        }
        crow.onAct = { [weak self] act in if self?.isInView == false { self?.notify("Crow paused something suspicious", "\(act.name). \(act.what).") } }
        watches = [
            FolderWatch(Self.watched) { [weak self] files in Task { @MainActor in await self?.crow.arrived(files) } },
            FolderWatch(StartupItem.folders) { [weak self] _ in Task { @MainActor in await self?.startupChanged(scan: true) } },
        ]
        weekly.interval = 86_400; weekly.repeats = true
        weekly.schedule { [weak self] done in
            Task { @MainActor in self?.reloadRules(); self?.scanIfDue(); done(.finished) }
        }
    }

    private func lookAround() async {
        if !hasAccess, DiskAccess.isOn() { start() }   // just switched on
        if let end = crow.napUntil, end <= .now { crow.nap(until: nil) }
        if hasAccess { await crow.checkRunning() }
        for snoop in crow.refreshSnoops(await Task.detached(priority: .utility) { Snoop.current() }.value) where !crow.isNapping {
            notify(snoop.sense == .camera ? "Your camera turned on" : "\(programName(snoop.program)) \(snoop.sense.does)", snoop.sense == .camera ? "If that wasn’t you, open Crow." : "Crow only tells you the first time.")
        }
    }
    private func startupChanged(scan: Bool) async {
        let sawEverything = hasAccess
        let new = crow.refreshStartup(await Task.detached(priority: .utility) { StartupItem.all() }.value, sawEverything: sawEverything)
        new.forEach(announce)
        if scan { await crow.arrived(new.map { URL(filePath: $0.program) }) }
    }
    private var isInView: Bool { NSApp.isActive && homeIsShowing && NSApp.windows.contains { $0.identifier?.rawValue == "main" && $0.isVisible } }
    private func scanIfDue() {
        if Date.now.timeIntervalSince(crow.lastScan?.date ?? .distantPast) > 7 * 86_400 { scanEverything() }
    }
    private func announce(_ item: StartupItem) { notify("Something new starts with your Mac", "\(item.label)\n\(item.program)") }
    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent(); content.title = title; content.body = body; content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive _: UNNotificationResponse) async {
        await MainActor.run { NSApp.activate(); NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil) }
    }
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions { [.banner] }

    /// macOS sometimes holds back a new permission until the app starts again.
    static func reopen() {
        let fresh = NSWorkspace.OpenConfiguration(); fresh.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: fresh) { app, _ in
            // not from a task: quitting may have to wait for Homebrew, and no other task runs until this one ends
            if app != nil { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        }
    }
    static func openPrivacySettings(_ page: String = "Privacy_AllFiles") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!) }
}
