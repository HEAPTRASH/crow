import CryptoKit
import Foundation
import Testing
@testable import CrowCore

@Suite struct FeedTests {
    let nest: Nest, key = Curve25519.Signing.PrivateKey(), feed: Feed
    init() throws {
        nest = try Nest()
        try nest.file("innocent/ls", "a perfectly good program")
        feed = Feed(bundled: nest.dir.appending(path: "bundled"), saved: nest.dir.appending(path: "home/saved"), source: nest.dir.appending(path: "online"),
                    key: key.publicKey, innocent: [nest.dir.appending(path: "innocent")])
    }
    func list(_ day: Double, _ rules: Data = Nest.rules) -> BugList { BugList(date: Date(timeIntervalSince1970: day * 86_400), files: rules, behaviour: Nest.rules) }
    func put(_ list: BugList, _ name: String, by signer: Curve25519.Signing.PrivateKey? = nil) throws { try list.sealed(with: signer ?? key).write(to: nest.dir.appending(path: name)) }

    @Test func aNewerListIsUsedAndRemembered() async throws {
        try put(list(1), "bundled"); try put(list(2), "online")
        #expect(try await feed.update()?.date == list(2).date)
        #expect(feed.newest()?.date == list(2).date)
        #expect(feed.newest()?.files == Nest.rules)
    }
    @Test func olderListsAndOlderAppsStillWork() throws {
        // Crow 0.1 knows only these three
        struct Old: Codable { let date: Date, files: Data, behaviour: Data }
        let old = try PropertyListEncoder().encode(Old(date: .now, files: Nest.rules, behaviour: Nest.rules)), new = try PropertyListEncoder().encode(BugList(date: .now, files: Nest.rules, behaviour: Nest.rules, fine: ["x"]))
        #expect(try PropertyListDecoder().decode(BugList.self, from: old).fine == nil)
        #expect(try PropertyListDecoder().decode(Old.self, from: new).files == Nest.rules)
    }
    @Test func nothingHappensWhenTheListIsTheSame() async throws {
        try put(list(1), "bundled"); try put(list(1), "online")
        #expect(try await feed.update() == nil)
    }
    @Test func anOldListCannotReplaceANewerOne() async throws {
        try put(list(5), "bundled"); try put(list(2), "online")
        #expect(try await feed.update() == nil)
        #expect(feed.newest()?.date == list(5).date)
    }
    @Test func aListSignedBySomeoneElseIsRefused() async throws {
        try put(list(1), "bundled"); try put(list(2), "online", by: .init())
        await #expect(throws: (any Error).self) { try await feed.update() }
        #expect(feed.newest()?.date == list(1).date)
    }
    @Test func aListChangedOnTheWayIsRefused() async throws {
        var data = try list(2).sealed(with: key); data[data.count - 1] ^= 1
        try data.write(to: nest.dir.appending(path: "online"))
        await #expect(throws: (any Error).self) { try await feed.update() }
        #expect(throws: (any Error).self) { try BugList(sealed: Data(), key: key.publicKey) }
    }
    @Test func aSavedListSomeoneTamperedWithIsIgnored() throws {
        try put(list(1), "bundled"); try nest.file("home/saved", "nonsense")
        #expect(feed.newest()?.date == list(1).date)
    }
    @Test func aListThatBlamesNormalProgramsIsRefused() async throws {
        try put(list(1), "bundled"); try put(list(2, Data(#"rule Oops { strings: $a = "good program" condition: $a }"#.utf8)), "online")
        await #expect(throws: (any Error).self) { try await feed.update() }
        #expect(feed.newest()?.date == list(1).date)
    }
    @Test func aConfirmedFalseAlarmUnblocksTheList() async throws {
        let rule = Data(#"rule Oops { strings: $a = "good program" condition: $a }"#.utf8), fine = try MalwareScanner.fingerprint(nest.dir.appending(path: "innocent/ls"))
        try put(list(1), "bundled"); try put(BugList(date: list(2).date, files: rule, behaviour: Nest.rules, fine: [fine]), "online")
        #expect(try await feed.update()?.fine == [fine])
    }
    @Test func aListWithBrokenRulesIsRefused() async throws {
        try put(list(1), "bundled"); try put(list(2, Data("rule { nope".utf8)), "online")
        await #expect(throws: (any Error).self) { try await feed.update() }
        #expect(feed.newest()?.date == list(1).date)
    }
}
