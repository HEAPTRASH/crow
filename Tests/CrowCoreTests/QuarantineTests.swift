import Foundation
import Testing
@testable import CrowCore

@Suite struct QuarantineTests {
    let nest: Nest
    init() throws { nest = try Nest() }
    func threat(_ url: URL) -> Threat { Threat(file: url, rule: "R") }

    @Test func locksAFileAwaySoItCannotRun() throws {
        let f = try nest.file("bad.sh", "boo", mode: 0o755)
        let c = try nest.quarantine.lock(threat(f))
        #expect(!nest.exists(f))
        #expect(nest.quarantine.captives().map(\.id) == [c.id])
        #expect(access(nest.quarantine.cell(c).path, R_OK) != 0)
        #expect(access(nest.quarantine.cell(c).path, X_OK) != 0)
    }
    @Test func restoresAFileExactlyAsItWas() throws {
        let f = try nest.file("sub/bad.sh", "boo", mode: 0o755)
        let c = try nest.quarantine.lock(threat(f))
        try FileManager.default.removeItem(at: f.deletingLastPathComponent())
        try nest.quarantine.release(c)
        #expect(try String(contentsOf: f, encoding: .utf8) == "boo")
        #expect(access(f.path, X_OK) == 0)
        #expect(nest.quarantine.captives().isEmpty)
    }
    @Test func restoringNeverOverwritesANewerFile() throws {
        let f = try nest.file("doc.txt", "old"); let c = try nest.quarantine.lock(threat(f))
        try nest.file("doc.txt", "new")
        #expect(throws: (any Error).self) { try nest.quarantine.release(c) }
        #expect(try String(contentsOf: f, encoding: .utf8) == "new")
        #expect(nest.quarantine.captives().count == 1)
        #expect(access(nest.quarantine.cell(c).path, R_OK) != 0)
    }
    @Test func locksAndRestoresAWholeApp() throws {
        let inside = try nest.file("Bad.app/Contents/MacOS/x", "boo", mode: 0o755); let app = nest.dir.appending(path: "Bad.app")
        let c = try nest.quarantine.lock(threat(app))
        #expect(!nest.exists(app))
        try nest.quarantine.release(c)
        #expect(access(inside.path, X_OK) == 0)
    }
    @Test func aFileThatCannotBeMovedLeavesNothingBehind() throws {
        #expect(throws: (any Error).self) { try nest.quarantine.lock(threat(nest.dir.appending(path: "gone"))) }
        #expect(nest.quarantine.captives().isEmpty)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: nest.quarantine.folder.path))?.isEmpty ?? true)
    }
    @Test func deletesForGood() throws {
        let inside = try nest.file("Bad.app/x"); let c = try nest.quarantine.lock(threat(inside.deletingLastPathComponent()))
        try nest.quarantine.delete(c)
        #expect(!nest.exists(nest.quarantine.cell(c)))
        #expect(nest.quarantine.captives().isEmpty)
    }
    @Test func clearsOutOnlyWhatIsOlderThanThirtyDays() throws {
        let day = 86_400.0, now = Date.now
        try nest.quarantine.lock(threat(nest.file("old")), at: now - 31 * day)
        let fresh = try nest.quarantine.lock(threat(nest.file("fresh")), at: now - 29 * day)
        nest.quarantine.purge(now: now)
        #expect(nest.quarantine.captives().map(\.id) == [fresh.id])
    }

    // MARK: files that need an administrator, played by a shell that first unlocks the folder

    func protected(_ name: String) throws -> URL { let f = try nest.file("sys/\(name)", "boo", mode: 0o755); chmod(nest.dir.appending(path: "sys").path, 0o555); return f }
    func withAdmin(_ admin: @escaping @Sendable (String) throws -> Void) -> Quarantine { var q = nest.quarantine; q.asAdmin = admin; return q }
    func unlocked(_ command: String) throws {
        chmod(nest.dir.appending(path: "sys").path, 0o755)
        #expect(try nest.run("/bin/sh", "-c", command) == 0)
        chmod(nest.dir.appending(path: "sys").path, 0o555)
    }

    @Test func asksAnAdministratorOnlyWhenNeeded() throws {
        let f = try protected("it's $(touch hacked) \"bad\".sh"); defer { chmod(nest.dir.appending(path: "sys").path, 0o755) }
        let q = withAdmin(unlocked)
        let c = try q.lock(threat(f))
        #expect(!nest.exists(f))
        #expect(!nest.exists(nest.dir.appending(path: "hacked")))
        #expect(access(q.cell(c).path, R_OK) != 0)
        try q.release(c)
        #expect(try String(contentsOf: f, encoding: .utf8) == "boo")
        #expect(access(f.path, X_OK) == 0)
        #expect(q.captives().isEmpty)
    }
    @Test func sayingNoToTheAdministratorPromptChangesNothing() throws {
        let f = try protected("bad.sh"); defer { chmod(nest.dir.appending(path: "sys").path, 0o755) }
        let q = withAdmin { _ in throw CocoaError(.userCancelled) }
        #expect(throws: CocoaError.self) { try q.lock(threat(f)) }
        #expect(nest.exists(f))
        #expect(q.captives().isEmpty)
    }
    @Test func neverAsksForAnOrdinaryFile() throws {
        try withAdmin { _ in Issue.record("asked for an administrator") }.lock(threat(nest.file("a")))
    }
}
