import Foundation
import Testing
@testable import CrowCore

@MainActor @Suite struct CrowTests {
    let nest: Nest, defaults: UserDefaults, crow: Crow
    init() throws {
        nest = try Nest(); defaults = try #require(UserDefaults(suiteName: "crow-\(UUID().uuidString)"))
        crow = Crow(scanner: try nest.scanner(), quarantine: nest.quarantine, defaults: defaults)
    }
    func fullScan() async { crow.scan([nest.dir], full: true); await crow.job?.value }

    @Test func aCleanScanIsRememberedNextTime() async throws {
        try nest.file("a"); await fullScan()
        #expect(crow.face == .watching)
        #expect(crow.lastScan?.checked == 1)
        #expect(Crow(scanner: nil, quarantine: nest.quarantine, defaults: defaults).lastScan?.checked == 1)
    }
    @Test func catchesThenLocksUp() async throws {
        let f = try nest.file("a", Nest.bug); await fullScan()
        #expect(crow.face == .caught)
        crow.quarantineAll()
        #expect(crow.face == .watching)
        #expect(crow.captives.map(\.threat.file) == [f])
        #expect(!nest.exists(f))
    }
    @Test func keptFilesStayQuietUntilTheyChange() async throws {
        let f = try nest.file("a", Nest.bug); await fullScan()
        crow.keep(try #require(crow.caught.first)); await fullScan()
        #expect(crow.caught.isEmpty)
        try nest.file("a", Nest.bug + " changed"); await fullScan()
        #expect(crow.caught.map(\.file) == [f])
    }
    @Test func aFalseAlarmGoesAwayWithTheNextBugList() async throws {
        let f = try nest.file("a", Nest.bug); try nest.file("b", Nest.bug + "!"); await fullScan()
        #expect(crow.caught.count == 2)
        crow.load(try nest.scanner(), fine: [try MalwareScanner.fingerprint(f)])
        #expect(crow.caught.map(\.file.lastPathComponent) == ["b"])
        await fullScan()
        #expect(crow.caught.map(\.file.lastPathComponent) == ["b"])
        // the list decides, not something Crow remembered: once it's off the list, it's caught again
        crow.load(try nest.scanner()); await fullScan()
        #expect(crow.caught.count == 2)
    }
    @Test func aFalseAlarmInsideAZipGoesAwayToo() async throws {
        try nest.file("in/a", Nest.bug); try nest.run("/usr/bin/zip", "-qr", "a.zip", "in"); let zip = nest.dir.appending(path: "a.zip")
        crow.load(try nest.scanner(), fine: [try MalwareScanner.fingerprint(zip)])
        crow.scan([zip], full: false); await crow.job?.value
        #expect(crow.caught.isEmpty); #expect(crow.lastCheck?.checked == 1)
    }
    @Test func keepingAFileDuringAScanSticks() async throws {
        try nest.file("a", Nest.bug); var told = 0; crow.onCatch = { [crow] in told += 1; $0.forEach(crow.keep) }
        await fullScan()
        #expect(crow.caught.isEmpty); #expect(told == 1)
    }
    @Test func keepWorksWhenPartOfAnAppIsGone() async throws {
        let f = try nest.file("A.app/plugin", Nest.bug); await fullScan()
        try FileManager.default.removeItem(at: f); crow.keep(try #require(crow.caught.first))
        #expect(crow.caught.isEmpty); #expect(crow.problems.isEmpty)
    }
    @Test func aScanFullOfBugsTellsYouTwiceAtMost() async throws {
        for i in 0..<400 { try nest.file("\(i)/a", Nest.bug) }
        var told: [Int] = []; crow.onCatch = { told.append($0.count) }
        await fullScan()
        #expect(told.count == 2); #expect(told.reduce(0, +) == 400)
    }
    @Test func aCheckThatFoundSomethingIsNotClean() async throws {
        try nest.file("a", Nest.bug); await fullScan(); #expect(crow.lastScan?.found == 1)
        crow.quarantineAll(); await fullScan(); #expect(crow.lastScan?.found == 0)
        let old = try JSONDecoder().decode(Crow.Scan.self, from: Data(#"{"date":0,"checked":5,"unreadable":0}"#.utf8)); #expect(old.checked == 5)   // saved by version 0.1
    }
    @Test func aRestoredFileIsNotCaughtAgain() async throws {
        try nest.file("a", Nest.bug); await fullScan(); crow.quarantineAll()
        crow.release(try #require(crow.captives.first)); await fullScan()
        #expect(crow.caught.isEmpty)
        #expect(crow.captives.isEmpty)
    }
    @Test func aStoppedScanNeverCountsAsAllClear() async throws {
        for i in 0..<500 { try nest.file("f\(i)") }
        crow.scan([nest.dir], full: true); crow.stop(); await crow.job?.value
        #expect(crow.lastScan == nil)
        #expect(crow.progress == nil)
    }
    @Test func checkingOneFileDoesNotReplaceTheFullScan() async throws {
        let f = try nest.file("a"); crow.scan([f], full: false); await crow.job?.value
        #expect(crow.lastScan == nil)
        #expect(crow.lastCheck?.checked == 1)
    }
    @Test func aFailedQuarantineKeepsTheWarning() async throws {
        let f = try nest.file("a", Nest.bug); await fullScan()
        chmod(nest.dir.path, 0o555); defer { chmod(nest.dir.path, 0o755) }   // nothing can be moved out of here
        crow.quarantineAll()
        #expect(crow.caught.map(\.file) == [f])
        #expect(crow.problems.count == 1)
    }
    @Test func remembersEveryProblemUntilSomeoneSawIt() {
        crow.complain("One: no internet."); crow.complain("Two: cancelled."); crow.complain("One: no internet.")
        #expect(crow.problems == ["One: no internet.", "Two: cancelled."], "each once")
    }
    @Test func forgetsABugTheUserAlreadyDeleted() async throws {
        let f = try nest.file("a", Nest.bug); try nest.file("b", Nest.bug); await fullScan()
        try FileManager.default.removeItem(at: f); crow.forgetMissing()
        #expect(crow.caught.map(\.file.lastPathComponent) == ["b"])
        #expect(crow.problems.isEmpty)
    }
    @Test func sleepsWithoutRules() { #expect(Crow(scanner: nil, quarantine: nest.quarantine, defaults: defaults).face == .asleep) }
    @Test func newArrivalsAreCheckedUnlessNapping() async throws {
        var told = 0; crow.onCatch = { told += $0.count }
        let f = try nest.file("a", Nest.bug)
        crow.nap(until: .now + 60); await crow.arrived([f]); #expect(crow.caught.isEmpty)
        crow.nap(until: nil); await crow.arrived([f]); await crow.arrived([f])
        #expect(crow.caught.count == 1)
        #expect(told == 1)
    }
    @Test func aFolderFullOfArrivalsIsCheckedOnce() async throws {
        try nest.file("pack/in/a", Nest.bug); var told = 0; crow.onCatch = { told += $0.count }
        #expect(Crow.topmost([nest.dir.appending(path: "pack/in/a"), nest.dir.appending(path: "pack/in"), nest.dir.appending(path: "pack"), nest.dir.appending(path: "packet")]).map(\.lastPathComponent).sorted() == ["pack", "packet"])
        // everything that lands during a check waits for the next one, and nothing is forgotten
        let late = try nest.file("late", Nest.bug)
        async let first: Void = crow.arrived([nest.dir.appending(path: "pack")]); async let second: Void = crow.arrived([late])
        _ = await (first, second)
        for _ in 0..<100 where crow.caught.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(crow.caught.count == 2); #expect(told == 2)
    }
    @Test func onlyNewStartupItemsRaiseAnAlert() throws {
        func add(_ n: String) throws { try PropertyListSerialization.data(fromPropertyList: ["Label": n, "Program": "/bin/ls", "RunAtLoad": true], format: .xml, options: 0).write(to: nest.dir.appending(path: "\(n).plist")) }
        try add("old"); #expect(crow.refreshStartup(StartupItem.all(in: [nest.dir])).isEmpty)
        try add("new"); #expect(crow.refreshStartup(StartupItem.all(in: [nest.dir])).map(\.label) == ["new"])
        #expect(crow.refreshStartup(StartupItem.all(in: [nest.dir])).isEmpty)
        #expect(crow.startup.count == 2)
    }
    @Test func startupItemsSeenWithoutPermissionAreNotCompared() throws {
        func item(_ n: String) throws -> StartupItem { try PropertyListSerialization.data(fromPropertyList: ["Label": n, "Program": "/bin/ls", "RunAtLoad": true], format: .xml, options: 0).write(to: nest.dir.appending(path: "\(n).plist")); return try #require(StartupItem.all(in: [nest.dir]).first { $0.label == n }) }
        let a = try item("a"), b = try item("b")
        #expect(crow.refreshStartup([a, b]).isEmpty)
        #expect(crow.refreshStartup([a], sawEverything: false).isEmpty)
        #expect(crow.refreshStartup([a, b]).isEmpty)
    }

    // MARK: running programs. Tests only ever hand Crow the process they started themselves.

    func start(_ text: String) throws -> (Process, Processes.Running) {
        let script = try nest.file("run me.sh", "# \(text)\nwhile :; do sleep 0.2; done"), p = Process()
        p.executableURL = URL(filePath: "/bin/sh"); p.arguments = [script.path]; try p.run()
        return (p, try #require(Processes.list().first { $0.pid == p.processIdentifier }))
    }
    @Test func pausesABugThatIsAlreadyRunningUntilTheUserDecides() async throws {
        let (p, running) = try start(Nest.bug); defer { kill(p.processIdentifier, SIGKILL) }
        await crow.checkRunning([running])
        let bug = try #require(crow.caught.first)
        #expect(crow.isPaused(bug))
        #expect(Processes.isPaused(running))
        crow.keep(bug)
        #expect(!Processes.isPaused(running))
        #expect(p.isRunning)
    }
    @Test func quarantineStopsTheProgram() async throws {
        let (p, running) = try start(Nest.bug); defer { kill(p.processIdentifier, SIGKILL) }
        await crow.checkRunning([running]); crow.quarantineAll(); p.waitUntilExit()
        #expect(p.terminationReason == .uncaughtSignal)
        #expect(crow.captives.count == 1)
    }
    @Test func openingABugThatWasAlreadyCaughtPausesIt() async throws {
        let script = try nest.file("run me.sh", "# \(Nest.bug)\nwhile :; do sleep 0.2; done"); await crow.arrived([script])
        let bug = try #require(crow.caught.first); #expect(!crow.isPaused(bug)); var told = 0; crow.onCatch = { told += $0.count }
        let (p, running) = try start(Nest.bug); defer { kill(p.processIdentifier, SIGKILL) }
        await crow.checkRunning([running])
        #expect(Processes.isPaused(running)); #expect(crow.isPaused(bug)); #expect(told == 1)
    }
    @Test func rulesThatArriveDuringALookAreUsedRightAfter() async throws {
        let (p, running) = try start("brand new bug"); defer { kill(p.processIdentifier, SIGKILL) }
        let look = Task { await crow.checkRunning([running]) }; await Task.yield()
        crow.load(try MalwareScanner(rules: [Data(#"rule N { strings: $a = "brand new" condition: $a }"#.utf8)])); await look.value
        await crow.checkRunning([running])
        #expect(crow.caught.count == 1)
    }
    @Test func leavesCleanProgramsRunning() async throws {
        let (p, running) = try start("fine"); defer { kill(p.processIdentifier, SIGKILL) }
        await crow.checkRunning([running])
        #expect(crow.caught.isEmpty && !Processes.isPaused(running))
    }
    @Test func readingABugIsNotRunningIt() throws {
        let f = try nest.file("a.sh", Nest.bug), p = Process()
        p.executableURL = URL(filePath: "/usr/bin/tail"); p.arguments = ["-f", f.path]; p.standardOutput = FileHandle.nullDevice; try p.run(); defer { p.terminate() }
        #expect(Processes.running(f).isEmpty)
    }

    // MARK: snoops

    @Test func alertsOnceForEachNewListener() {
        let keys = Snoop(sense: .keyboard, program: "/bin/ls"), mic = Snoop(sense: .microphone, program: "/bin/ls")
        #expect(crow.refreshSnoops([keys]).isEmpty)
        #expect(crow.refreshSnoops([keys, mic]) == [mic])
        #expect(crow.refreshSnoops([]).isEmpty)
        #expect(crow.refreshSnoops([mic]).isEmpty)
        #expect(crow.snoops == [mic])
    }
    @Test func alertsEveryTimeTheCameraTurnsOn() {
        let camera = Snoop(sense: .camera, program: "")
        #expect(crow.refreshSnoops([]).isEmpty)
        #expect(crow.refreshSnoops([camera]) == [camera]); #expect(crow.refreshSnoops([camera]).isEmpty)
        #expect(crow.refreshSnoops([]).isEmpty); #expect(crow.refreshSnoops([camera]) == [camera])
    }
    @Test func aNewerBugListTakesEffectRightAway() async throws {
        let f = try nest.file("a", "brand new bug"); await crow.arrived([f]); #expect(crow.caught.isEmpty)
        crow.load(try MalwareScanner(rules: [Data(#"rule N { strings: $a = "brand new" condition: $a }"#.utf8)]))
        await crow.arrived([f]); #expect(crow.caught.count == 1)
    }
}

@Suite struct FolderWatchTests {
    @Test(.timeLimit(.minutes(1))) func noticesNewFilesAndFoldersMovedIn() async throws {
        let nest = try Nest(), outside = try Nest(); try outside.file("pack/inner")
        let (stream, out) = AsyncStream.makeStream(of: [URL].self)
        let watch = FolderWatch([nest.dir], delay: 0.1) { out.yield($0) }
        defer { withExtendedLifetime(watch) {} }
        try await Task.sleep(for: .milliseconds(500))
        try nest.file("new.txt"); try FileManager.default.moveItem(at: outside.dir.appending(path: "pack"), to: nest.dir.appending(path: "pack"))
        _ = Task { try await Task.sleep(for: .seconds(10)); out.finish() }
        var seen: Set<String> = []
        for await urls in stream { seen.formUnion(urls.map(\.lastPathComponent)); if seen.isSuperset(of: ["new.txt", "pack"]) { break } }
        #expect(seen.isSuperset(of: ["new.txt", "pack"]))
    }
}
