import Foundation
import Testing
@testable import CrowCore

/// Every test gets a pretend home folder and a pretend Trash, so nothing real is ever touched.
@Suite struct CleanerTests {
    let nest: Nest, cleaner: Cleaner
    init() throws {
        nest = try Nest(); let trash = nest.dir.appending(path: "Trashed")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        cleaner = Cleaner(home: nest.dir.appending(path: "home"), appFolders: [nest.dir.appending(path: "Apps")]) { try FileManager.default.moveItem(at: $0, to: trash.appending(path: $0.lastPathComponent)) }
    }
    func names(_ kind: Junk.Kind, running: Set<String> = [], now: Date = .now) async -> Set<String> {
        Set(await cleaner.look(running: running, now: now).first { $0.kind == kind }?.items.map(\.url.lastPathComponent) ?? [])
    }
    @discardableResult func home(_ path: String, _ text: String = "hello") throws -> URL { try nest.file("home/" + path, text) }
    func has(_ path: String) -> Bool { nest.exists(nest.dir.appending(path: path)) }
    @discardableResult func app(_ name: String, _ id: String) throws -> InstalledApp {
        try nest.file("Apps/\(name).app/Contents/MacOS/x")
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name], format: .xml, options: 0).write(to: nest.dir.appending(path: "Apps/\(name).app/Contents/Info.plist"))
        return try #require(cleaner.apps().first { $0.id == id })
    }

    // MARK: junk

    @Test func findsCachesAndAddsUpTheirSize() async throws {
        try home("Library/Caches/com.some.app/deep/a", String(repeating: "x", count: 50_000)); try home("Library/Caches/pip/b")
        let junk = try #require(await cleaner.look(running: []).first { $0.kind == .caches })
        #expect(Set(junk.items.map(\.url.lastPathComponent)) == ["com.some.app", "pip"])
        #expect(junk.size >= 50_000 && junk.size < 200_000)
    }
    @Test func leavesAppleCachesAndThingsThatOnlyLookLikeCaches() async throws {
        for n in ["com.apple.Safari", "CloudKit", "ms-playwright", "org.crowapp.Crow"] { try home("Library/Caches/\(n)/a") }
        try home("Library/Caches/JetBrains/IntelliJ/LocalHistory/changes"); try home("Library/Caches/Google/AndroidStudio/LocalHistory/changes")
        #expect(await names(.caches).isEmpty)
    }
    @Test func leavesCachesOfAppsThatAreOpen() async throws {
        for n in ["com.some.app", "Google", "Slack", "com.other.thing"] { try home("Library/Caches/\(n)/a") }
        #expect(await names(.caches, running: ["com.some.app", "com.google.Chrome", "Slack"]) == ["com.other.thing"])
    }
    @Test func neverFollowsLinks() async throws {
        let precious = try home("Documents/thesis.txt")
        try home("Library/Caches/com.real/a")
        try FileManager.default.createSymbolicLink(at: nest.dir.appending(path: "home/Library/Caches/com.link"), withDestinationURL: precious.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(at: nest.dir.appending(path: "home/Library/Logs"), withDestinationURL: precious.deletingLastPathComponent())
        let junk = await cleaner.look(running: [])
        #expect(!junk.contains { $0.kind == .logs })
        _ = await cleaner.clean(junk)
        #expect(nest.exists(precious)); #expect(!has("home/Library/Caches/com.real"))
    }
    @Test func doesNotDeleteAFolderSwappedForALinkAfterLooking() async throws {
        let precious = try home("Documents/com.real/thesis.txt"); try home("Library/Caches/com.real/a")
        let junk = await cleaner.look(running: []), caches = nest.dir.appending(path: "home/Library/Caches")
        try FileManager.default.removeItem(at: caches); try FileManager.default.createSymbolicLink(at: caches, withDestinationURL: nest.dir.appending(path: "home/Documents"))
        let result = await cleaner.clean(junk)
        #expect(nest.exists(precious)); #expect(result.failed.count == 1); #expect(result.freed == 0)
    }
    @Test func onlyOldInstallersCountAndTheyGoToTheTrash() async throws {
        let month = Date.now + 40 * 86_400
        for n in ["Old.dmg", "Old.pkg", "photo.jpg"] { try home("Downloads/\(n)") }
        #expect(await names(.installers).isEmpty)
        #expect(await names(.installers, now: month) == ["Old.dmg", "Old.pkg"])
        let result = await cleaner.clean(await cleaner.look(running: [], now: month).filter { $0.kind == .installers })
        #expect(has("Trashed/Old.dmg") && has("home/Downloads/photo.jpg") && !has("home/Downloads/Old.dmg"))
        #expect(result.freed == 0 && result.trashed > 0)
    }
    @Test func cleansOnlyWhatWasPicked() async throws {
        try home("Library/Caches/com.some.app/a"); try home("Library/Logs/app.log"); try home(".Trash/old")
        let result = await cleaner.clean(await cleaner.look(running: []).filter { $0.kind == .caches })
        #expect(result.failed.isEmpty && result.freed > 0)
        #expect(!has("home/Library/Caches/com.some.app") && has("home/Library/Caches") && has("home/Library/Logs/app.log") && has("home/.Trash/old"))
    }
    @Test func developerFilesAreFoundUnlessXcodeIsOpen() async throws {
        try home("Library/Developer/Xcode/DerivedData/App/a"); try home(".npm/_cacache/b"); try home("Library/Developer/Xcode/Archives/keep/me")
        #expect(await names(.developer) == ["DerivedData", "_cacache"])
        #expect(await names(.developer, running: ["com.apple.dt.Xcode"]) == ["_cacache"])
    }
    @Test func saysWhatItCouldNotDelete() async throws {
        try home("Library/Caches/com.stuck/a"); let caches = nest.dir.appending(path: "home/Library/Caches").path
        let junk = await cleaner.look(running: []); chmod(caches + "/com.stuck", 0o555); defer { chmod(caches + "/com.stuck", 0o755) }
        #expect(await cleaner.clean(junk).failed.map(\.lastPathComponent) == ["com.stuck"])
    }

    @Test @MainActor func onlyTickedThingsGoAndAppsOpenedMeanwhileAreSpared() async throws {
        for f in ["Library/Caches/com.some.app/a", "Library/Caches/com.just.opened/a", "Library/Logs/app.log", ".Trash/old"] { try home(f) }
        let tidy = Tidy(cleaner); await tidy.look(running: []); tidy.picked = [.caches]
        await tidy.clean(running: ["com.just.opened"])
        #expect(!has("home/Library/Caches/com.some.app") && has("home/Library/Caches/com.just.opened") && has("home/Library/Logs/app.log") && has("home/.Trash/old"))
        guard case .done(let result) = tidy.step else { Issue.record("not done"); return }
        #expect(result.failed.isEmpty && result.freed > 0)
    }

    // MARK: uninstalling

    @Test func findsWhatAnAppLeavesBehind() throws {
        let slack = try app("Slacker", "com.tiny.slacker"); try app("Other", "com.tiny.other")
        let mine = ["Library/Application Support/Slacker/db", "Library/Application Support/com.tiny.slacker/x", "Library/Caches/com.tiny.slacker/x", "Library/Preferences/com.tiny.slacker.plist", "Library/Preferences/com.tiny.slacker.helper.plist",
                    "Library/Containers/com.tiny.slacker/x", "Library/Group Containers/ABCDE12345.com.tiny.slacker/x", "Library/Saved Application State/com.tiny.slacker.savedState/x", "Library/LaunchAgents/com.tiny.slacker.plist"]
        let others = ["Library/Application Support/Other/db", "Library/Application Support/Slacker Pro/db", "Library/Preferences/com.tiny.slackerpro.plist", "Library/Preferences/com.tiny.other.plist", "Library/Group Containers/ABCDE12345.com.tiny/x", "Documents/Slacker/x"]
        for f in mine + others { try home(f) }
        let found = cleaner.leftovers(of: slack).map { $0.url.path.replacing(cleaner.home.path + "/", with: "") }
        #expect(Set(found) == Set(mine.map { $0.hasSuffix(".plist") ? $0 : ($0 as NSString).deletingLastPathComponent }))
    }
    @Test func keepsSettingsThatAnotherInstalledAppStillUses() throws {
        let one = try app("Editor", "com.tiny.editor"); try app("Editor Helper", "com.tiny.editor.helper")
        try home("Library/Preferences/com.tiny.editor.plist"); try home("Library/Preferences/com.tiny.editor.helper.plist")
        #expect(cleaner.leftovers(of: one).map(\.url.lastPathComponent) == ["com.tiny.editor.plist"])
        try nest.file("Apps/Copy/Editor.app/Contents/MacOS/x"); try FileManager.default.copyItem(at: one.url.appending(path: "Contents/Info.plist"), to: nest.dir.appending(path: "Apps/Copy/Editor.app/Contents/Info.plist"))
        #expect(cleaner.leftovers(of: one).isEmpty)
    }
    @Test func anAppAndAShortcutToItAreOneApp() throws {
        try nest.file("Apps/VPN/VPN Connect.app/x"); let real = nest.dir.appending(path: "Apps/VPN/VPN Connect.app")
        try FileManager.default.createDirectory(at: real.appending(path: "Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "org.vpn.app"], format: .xml, options: 0).write(to: real.appending(path: "Contents/Info.plist"))
        try FileManager.default.createSymbolicLink(at: nest.dir.appending(path: "Apps/VPN Connect.app"), withDestinationURL: real)
        #expect(cleaner.apps().map(\.url.canonical) == [real.canonical]); #expect(cleaner.apps().first?.url.path.contains("/VPN/") == true)
    }
    @Test func uninstallingMovesTheAppAndItsFilesToTheTrash() async throws {
        let slack = try app("Slacker", "com.tiny.slacker"); try home("Library/Preferences/com.tiny.slacker.plist")
        let failed = cleaner.uninstall(slack, with: cleaner.leftovers(of: slack))
        #expect(failed.isEmpty)
        #expect(has("Trashed/Slacker.app") && has("Trashed/com.tiny.slacker.plist") && !has("Apps/Slacker.app"))
    }
    @Test func keepsTheFilesWhenTheAppItselfWontGo() throws {
        let slack = try app("Slacker", "com.tiny.slacker"); try home("Library/Preferences/com.tiny.slacker.plist")
        let stuck = Cleaner(home: cleaner.home, appFolders: cleaner.appFolders) { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(stuck.uninstall(slack, with: stuck.leftovers(of: slack)).map(\.lastPathComponent) == ["Slacker.app"])
        #expect(has("home/Library/Preferences/com.tiny.slacker.plist"))
    }
    @Test func neverOffersAppleAppsOrCrowItself() throws {
        try nest.file("Apps/Thing.app/Contents/MacOS/x")   // no Info.plist
        for (n, id) in [("Safari", "com.apple.Safari"), ("Crow", "org.crowapp.Crow"), ("Evil", "../../Documents"), ("Star", "*"), ("Good", "com.good")] {
            try nest.file("Apps/\(n).app/x"); try FileManager.default.createDirectory(at: nest.dir.appending(path: "Apps/\(n).app/Contents"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0).write(to: nest.dir.appending(path: "Apps/\(n).app/Contents/Info.plist"))
        }
        #expect(cleaner.apps().map(\.id) == ["com.good"])
    }

    // MARK: big files

    @Test func findsBigFilesButNotInsideLibrariesOrApps() async throws {
        let big = String(repeating: "x", count: 300_000)
        for f in ["Movies/film.mov", "Documents/deep/er/disk.img", "Library/huge.db", "Pictures/Photos Library.photoslibrary/huge", ".hidden/huge"] { try home(f, big) }
        try home("Documents/small.txt")
        #expect(await cleaner.bigFiles(over: 200_000).map(\.url.lastPathComponent).sorted() == ["disk.img", "film.mov"])
    }
}
