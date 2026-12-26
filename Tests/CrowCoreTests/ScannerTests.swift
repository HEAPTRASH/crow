import Foundation
import Testing
@testable import CrowCore

@Suite struct ScannerTests {
    let nest: Nest, scanner: MalwareScanner
    init() throws { nest = try Nest(); scanner = try nest.scanner() }
    func sweep(_ skipping: [URL] = [], allowed: Set<String> = []) async -> MalwareScanner.Report {
        await scanner.sweep([nest.dir], skipping: skipping, allowed: allowed) { _ in }
    }

    @Test func findsABugAndNamesIt() throws {
        #expect(try scanner.check(nest.file("a.sh", "x \(Nest.bug) y")) == "XProtect_MACOS_ADLOAD_TEST")
        #expect(Threat(file: nest.dir, rule: "XProtect_MACOS_ADLOAD_TEST").name == "Adload")
    }
    @Test func leavesCleanAndEmptyFilesAlone() throws {
        #expect(try scanner.check(nest.file("a.txt")) == nil)
        #expect(try scanner.check(nest.file("empty", "")) == nil)
    }
    @Test func sweepCountsEveryFileIncludingHiddenOnes() async throws {
        try nest.file("one.txt"); try nest.file("deep/er/.hidden", Nest.bug)
        let report = await sweep()
        #expect(report.checked == 2)
        #expect(report.threats.map(\.file.lastPathComponent) == [".hidden"])
        #expect(report.finished)
    }
    @Test func sweepOfASingleFileWorks() async throws {
        let f = try nest.file("one.sh", Nest.bug)
        let report = await scanner.sweep([f], skipping: [], allowed: []) { _ in }
        #expect(report.threats.map(\.file) == [f])
        #expect(report.unreadable == 0)
    }
    @Test func saysSoWhenAFileCannotBeRead() async throws {
        try nest.file("locked", Nest.bug, mode: 0)
        let report = await sweep()
        #expect(report.unreadable == 1)
        #expect(report.checked == 0)
    }
    @Test func reportsTheWholeAppOnceEvenWithTwoBadFilesInside() async throws {
        try nest.file("Outer.app/Contents/MacOS/x", Nest.bug); try nest.file("Outer.app/Contents/Inner.app/y", Nest.bug)
        let report = await sweep()
        #expect(report.threats.map(\.file.lastPathComponent) == ["Outer.app"])
        #expect(report.threats.first?.matches.count == 2)
    }
    @Test(.timeLimit(.minutes(1))) func doesNotFollowLinksOrHangOnPipes() async throws {
        let elsewhere = try Nest(); let target = try elsewhere.file("bad", Nest.bug)
        try FileManager.default.createSymbolicLink(at: nest.dir.appending(path: "link"), withDestinationURL: target)
        #expect(mkfifo(nest.dir.appending(path: "pipe").path, 0o644) == 0)
        let report = await sweep()
        #expect(report.threats.isEmpty)
        #expect(report.unreadable == 0)
    }
    @Test func skipsItsOwnQuarantineAndFilesTheUserKept() async throws {
        try nest.file("jail/x", Nest.bug + " jailed"); let kept = try nest.file("kept", Nest.bug)
        // handed over as /var, found on disk as /private/var
        let jail = URL(filePath: nest.dir.path.replacing("/private/var", with: "/var")).appending(path: "jail")
        let report = await sweep([jail], allowed: [try MalwareScanner.fingerprint(kept)])
        #expect(report.threats.isEmpty)
    }
    @Test func stoppingEarlyIsNotReportedAsFinished() async throws {
        for i in 0..<500 { try nest.file("f\(i)") }
        let scanner = scanner, dir = nest.dir
        let task = Task { await scanner.sweep([dir], skipping: [], allowed: []) { _ in } }
        task.cancel()
        #expect(await task.value.finished == false)
    }
    @Test func brokenRulesAreAnError() throws {
        #expect(throws: (any Error).self) { try MalwareScanner(rules: [Data("rule { nope".utf8)]) }
    }
    @Test func oneBrokenListDoesNotSwitchOffTheOthers() throws {
        let both = try MalwareScanner(rules: [Data("rule { nope".utf8), Nest.rules])
        #expect(both.ruleCount == 1)
        #expect(try both.check(nest.file("a", Nest.bug)) != nil)
    }
    @Test func doesNotMistakeApplesBugListForABug() async throws {
        let real = try MalwareScanner(rules: MalwareScanner.appleRules())
        let report = await real.sweep([URL(filePath: "/Library/Apple/System/Library/CoreServices")], skipping: [], allowed: []) { _ in }
        #expect(report.checked > 0)
        #expect(report.threats.isEmpty)
    }
    @Test func applesRulesLoadAndCatchTheStandardTestFile() throws {
        let real = try MalwareScanner(rules: MalwareScanner.appleRules())
        let eicar = #"X5O!P%@AP[4\PZX54(P^)7CC)7}$"# + "EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
        let rule = try #require(try real.check(nest.file("eicar.com", eicar)))
        #expect(Threat(file: nest.dir, rule: rule).name == "Harmless test file")
        #expect(try real.check(URL(filePath: "/bin/ls")) == nil)
    }
    @Test func theBundledListLoadsAndCrowDoesNotCatchItself() async throws {
        let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let list = try BugList(sealed: Data(contentsOf: repo.appending(path: "Crow/Rules/bugs.crow")))
        let all = try MalwareScanner(rules: MalwareScanner.appleRules() + [list.files])
        #expect(all.ruleCount > 700)
        #expect(try MalwareScanner(rules: [list.behaviour]).ruleCount >= 6)
        #expect(await all.sweep(["Crow", "BugList", "Sources"].map { repo.appending(path: $0) }, skipping: [], allowed: []) { _ in }.threats.isEmpty)
    }
    @Test(arguments: [("Macos_Infostealer_Atomic_8e4b5b5d", "Atomic Stealer"), ("MacOS_Trojan_Metasploit_6cab0ec0", "Metasploit"), ("MacOS_Cryptominer_Xmrig_241780a1", "Xmrig"), ("Something_Else", "Known Mac malware")])
    func readsNamesFromPublicRules(rule: String, name: String) { #expect(Threat(file: nest.dir, rule: rule).name == name) }
}

@Suite struct PackedTests {
    let nest: Nest
    /// The bug is repeated so that zip really compresses it, instead of storing it as is.
    init() throws { nest = try Nest(); try nest.file("in/bad.sh", String(repeating: Nest.bug + "\n", count: 200)); try nest.file("in/ok.txt") }
    func found(_ name: String, limit: Int = 1 << 30) async throws -> MalwareScanner.Report {
        try await nest.scanner(unpackLimit: limit).sweep([nest.dir.appending(path: name)], skipping: [], allowed: []) { _ in }
    }

    @Test func looksInsideZips() async throws {
        try nest.run("/usr/bin/zip", "-qr", "a.zip", "in")
        #expect(try await found("a.zip").threats.map(\.file.lastPathComponent) == ["a.zip"])
    }
    @Test func looksInsideAZipInsideATarball() async throws {
        try nest.run("/usr/bin/zip", "-qr", "a.zip", "in"); try nest.run("/usr/bin/tar", "czf", "b.tgz", "a.zip")
        #expect(try await found("b.tgz").threats.count == 1)
    }
    @Test func looksInsideInstallers() async throws {
        #expect(try nest.run("/usr/bin/pkgbuild", "--root", "in", "--identifier", "org.crowapp.test", "--version", "1", "a.pkg") == 0)
        #expect(try await found("a.pkg").threats.count == 1)
    }
    @Test func aCleanZipIsClean() async throws {
        try nest.run("/usr/bin/zip", "-q", "a.zip", "in/ok.txt")
        let report = try await found("a.zip")
        #expect(report.threats.isEmpty && report.checked == 1 && report.unreadable == 0)
    }
    @Test func saysSoWhenAZipNeedsAPassword() async throws {
        try nest.run("/usr/bin/zip", "-qrP", "pw", "a.zip", "in")
        #expect(try await found("a.zip").unreadable == 1)
    }
    @Test func givesUpOnZipBombs() async throws {
        try nest.file("zeros", String(repeating: "0", count: 3 << 20)); try nest.run("/usr/bin/zip", "-q", "a.zip", "zeros")
        #expect(try await found("a.zip", limit: 1 << 20).unreadable == 1)
    }
    @Test func aFileThatOnlyLooksLikeAZipIsFine() async throws {
        try nest.file("fake", "PK\u{3}\u{4}not really")
        #expect(try await found("fake").checked == 1)
    }
    @Test(.timeLimit(.minutes(1))) func looksInsideDiskImagesAndCleansUp() async throws {
        try #require(try nest.run("/usr/bin/hdiutil", "create", "-quiet", "-srcfolder", "in", "-volname", "Crow Test", "a.dmg") == 0)
        let report = try await found("a.dmg")
        #expect(report.threats.map(\.file.lastPathComponent) == ["a.dmg"])
        #expect(!DiskImage.leftovers())
    }
    @Test(.timeLimit(.minutes(1))) func clearsAwayAnImageLeftOpenByACrash() throws {
        try nest.file("in/a"); try #require(try nest.run("/usr/bin/hdiutil", "create", "-quiet", "-srcfolder", "in", "-volname", "Crow Test", "a.dmg") == 0)
        let work = nest.dir.appending(path: "crow-image-x"); try FileManager.default.createDirectory(at: work.appending(path: "mounts"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: nest.dir.appending(path: "a.dmg"), to: work.appending(path: "copy.dmg"))
        try #require(try nest.run("/usr/bin/hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-mountrandom", work.appending(path: "mounts").path, work.appending(path: "copy.dmg").path) == 0)
        let mine = try nest.file("crow-image-notes/keep me"), live = nest.dir.appending(path: "crow-image-\(getpid())-x"); try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        DiskImage.cleanUp(in: nest.dir)
        #expect(!nest.exists(work)); #expect(nest.exists(mine)); #expect(nest.exists(live));   // another Crow is still busy with that one
        #expect(nest.exists(nest.dir.appending(path: "a.dmg")))
    }
}
