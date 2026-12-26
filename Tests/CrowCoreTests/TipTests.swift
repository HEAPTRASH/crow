import CryptoKit
import Foundation
import Testing
@testable import CrowCore

@Suite struct TipTests {
    let nest: Nest
    init() throws { nest = try Nest() }
    static let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64)

    /// What GitHub makes of the form once it's sent.
    func sent(_ url: URL, extra: String = "_No response_") throws -> String {
        let asked = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems).reduce(into: [:]) { $0[$1.name] = $1.value }
        let label = asked["template"] == "missed.yml" ? Tip.missedLabel : Tip.flaggedLabel
        return "### \(label)\n\n\(asked["files"]!.isEmpty ? "_No response_" : asked["files"]!)\n\n### Rule\n\n\(asked["rule"] ?? "_No response_")\n\n### Versions\n\n\(asked["versions"]!)\n\n### Anything else?\n\n\(extra)"
    }
    func body(_ files: String, _ label: String = Tip.missedLabel) -> String { "### \(label)\n\n\(files)\n\n### Rule\n\nx" }

    @Test func aMissedFileSurvivesTheTripThroughGitHub() throws {
        let f = try nest.file("Private/sam taxes.pdf", "hello"), url = try Tip.missed(f, version: "0.2")
        #expect(url.absoluteString.hasPrefix("https://github.com/HEAPTRASH/crow/issues/new?"))
        var list = try Reported(""); try list.add(sent(url), issue: 7)
        #expect(list.text == "bad \(try MalwareScanner.fingerprint(f)) 5 #7\n")
    }
    @Test func aReportNeverSaysWhatTheFileIsCalledOrWhereItIs() throws {
        let f = try nest.file("Private/taxes.pdf", Nest.bug), threat = Threat(match: f, rule: "MacOS_Trojan_X_1")
        for url in [try Tip.missed(f, version: "0.2"), try Tip.falseAlarm(threat, version: "0.2")] {
            let text = try #require(url.absoluteString.removingPercentEncoding)
            for secret in ["taxes", "Private", nest.dir.lastPathComponent, NSUserName(), "/Users"] { #expect(!text.contains(secret), "\(secret)") }
        }
    }
    @Test func anAppIsReportedByItsMainProgram() throws {
        let main = try nest.file("A.app/Contents/MacOS/A", "main"); try nest.file("A.app/Contents/Resources/x", "other")
        try nest.file("A.app/Contents/Info.plist", #"<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>A</string><key>CFBundleIdentifier</key><string>a.a</string></dict></plist>"#)
        #expect(try Tip.missed(nest.dir.appending(path: "A.app"), version: "1").absoluteString.contains(MalwareScanner.fingerprint(main)))
        #expect(throws: (any Error).self) { try Tip.missed(nest.dir, version: "1") }
    }
    @Test func aFalseAlarmListsEveryFileThatMatched() throws {
        var threat = Threat(match: try nest.file("A.app/one", "1"), rule: "MacOS_Trojan_X_1"); threat.matches.append(try nest.file("A.app/two", "22"))
        let url = try Tip.falseAlarm(threat, version: "0.2")
        var list = try Reported(""); try list.add(sent(url), issue: 3)
        #expect(list.fine == Set(try threat.matches.map(MalwareScanner.fingerprint))); #expect(list.rules.isEmpty)
        #expect(url.absoluteString.contains("MacOS_Trojan_X_1"))
    }
    @Test func aFalseAlarmAboutAProgramNeedsAPerson() throws {
        var list = try Reported("")
        #expect(throws: (any Error).self) { try list.add(sent(Tip.falseAlarm(rule: "Script from the internet", version: "1")), issue: 3) }
    }
    /// Whoever approves a report must be looking at exactly what gets added.
    @Test(arguments: [
        "<!-- ### \(Tip.missedLabel)\n\n\(a) 5\n\n### Rule -->\n### \(Tip.missedLabel)\n\n\(b) 5\n\n### Rule",   // hidden text first
        "Hello\n\n### \(Tip.missedLabel)\n\n\(a) 5\n\n### Rule", "### \(Tip.missedLabel)\n\n\(a) 5",
        "### \(Tip.missedLabel)\n\n\(a) 5 <!-- \n\(b) 5 -->\n\n### Rule", "### \(Tip.missedLabel)\n\n\(a.uppercased()) 5\n\n### Rule",
        "### \(Tip.missedLabel)\n\n\(a) 5\" or true\n\n### Rule", "### \(Tip.missedLabel)\n\n\(a) 0\n\n### Rule", "### \(Tip.missedLabel)\n\n\(a) 999999999\n\n### Rule",
        "### \(Tip.missedLabel)\n\n\(a) ٥\n\n### Rule", "### \(Tip.missedLabel)\n\n_No response_\n\n### Rule", "### Something else\n\n\(a) 5\n\n### Rule", "",
        "### \(Tip.missedLabel)\n\n\((0...20).map { String(format: "%064x 5", $0) }.joined(separator: "\n"))\n\n### Rule",
    ]) func anythingButAnUntouchedFormIsRefused(_ body: String) throws {
        var list = try Reported("")
        #expect(throws: (any Error).self) { try list.add(body, issue: 1) }
        #expect(list.text.isEmpty)
    }
    @Test func windowsLineEndingsAreFine() throws {
        var list = try Reported(""); try list.add(body("\(Self.a) 5\n\(Self.b) 6").replacing("\n", with: "\r\n"), issue: 1)
        #expect(list.text == "bad \(Self.a) 5 #1\nbad \(Self.b) 6 #1\n")
    }
    @Test func theLatestVerdictWinsAndNothingIsListedTwice() throws {
        var list = try Reported("# notes stay\nbad \(Self.a) 5 #1\n")
        try list.add(body("\(Self.a) 5"), issue: 2)
        #expect(list.text == "# notes stay\nbad \(Self.a) 5 #1\n")
        try list.add(body("\(Self.a) 5", Tip.flaggedLabel), issue: 3)
        #expect(list.text == "# notes stay\nfine \(Self.a) 5 #3\n")
    }
    /// Otherwise whoever made the malware could report it first with a wrong size, and nobody could correct it.
    @Test func theRightSizeStillCountsAfterAWrongOne() throws {
        let f = try nest.file("evil", "something new"), print = try MalwareScanner.fingerprint(f)
        var list = try Reported(""); try list.add(body("\(print) 5"), issue: 1); try list.add(sent(Tip.missed(f, version: "1")), issue: 2)
        #expect(try MalwareScanner(rules: [Data(list.rules.utf8)]).check(f) != nil)
    }
    @Test func aProgramThatIsALinkIsReportedAsWhatItPointsTo() throws {
        let real = try nest.file("A.app/Contents/Resources/real", "0123456789"), outside = try nest.file("outside", "x")
        let plist = #"<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>A</string><key>CFBundleIdentifier</key><string>a.a</string></dict></plist>"#
        for app in ["A.app", "B.app"] { try nest.file(app + "/Contents/Info.plist", plist); try FileManager.default.createDirectory(at: nest.dir.appending(path: app + "/Contents/MacOS"), withIntermediateDirectories: true) }
        try FileManager.default.createSymbolicLink(at: nest.dir.appending(path: "A.app/Contents/MacOS/A"), withDestinationURL: real)
        try FileManager.default.createSymbolicLink(at: nest.dir.appending(path: "B.app/Contents/MacOS/A"), withDestinationURL: outside)
        let url = try Tip.missed(nest.dir.appending(path: "A.app"), version: "1")
        let text = try #require(url.absoluteString.removingPercentEncoding), print = try MalwareScanner.fingerprint(real)
        #expect(text.contains("\(print) 10&"))
        #expect(text.contains("main program of an app"))   // whoever confirms it should know there's more to it
        #expect(Tip.program(nest.dir.appending(path: "B.app")) == nil)   // somebody else's program
    }
    @Test func aFalseAlarmSkipsFilesThatAreGone() throws {
        let gone = try nest.file("A.app/one", "1"); var threat = Threat(match: gone, rule: "MacOS_Trojan_X_1"); threat.matches.append(try nest.file("A.app/two", "22"))
        try FileManager.default.removeItem(at: gone)
        var list = try Reported(""); try list.add(sent(Tip.falseAlarm(threat, version: "1")), issue: 3)
        #expect(list.fine.count == 1)
        try FileManager.default.removeItem(at: nest.dir.appending(path: "A.app/two"))
        #expect(throws: (any Error).self) { try Tip.falseAlarm(threat, version: "1") }
    }
    @Test func aFalseAlarmCanBeAboutAHugeDiskImage() throws {
        var list = try Reported(""); try list.add(body("\(Self.a) 11000000000", Tip.flaggedLabel), issue: 1)
        #expect(list.fine == [Self.a])
    }
    /// One wrong confirmation mustn't freeze Finder everywhere, or stop updates for everyone.
    @Test func aReportAboutMacOSItselfIsIgnoredByCrowButRefusedByTheJob() async throws {
        let ls = URL(filePath: "/bin/ls"); var reported = try Reported(""); try reported.add(sent(Tip.missed(ls, version: "1")), issue: 1)
        let list = BugList(date: .now, files: Data(reported.rules.utf8), behaviour: Nest.rules)
        #expect(try MalwareScanner(rules: [list.files]).check(ls) == nil)
        try await list.tryOut(on: [ls])
        let refusal = await #expect(throws: (any Error).self) { try await list.tryOut(on: [ls], sparingApple: false) }
        #expect(refusal?.localizedDescription.contains("Reported_") == true)   // says which report to blame
        let copy = nest.dir.appending(path: "ls"); try nest.run("/bin/cp", "/bin/ls", "ls")
        #expect(try MalwareScanner(rules: [list.files]).check(copy) != nil)   // only the real one gets away with it
    }
    @Test(.timeLimit(.minutes(1))) func aPipeInPlaceOfAFileDoesntHangCrow() throws {
        try nest.run("/usr/bin/mkfifo", "pipe")
        #expect(throws: (any Error).self) { try MalwareScanner.fingerprint(nest.dir.appending(path: "pipe")) }
    }
    @Test func aBrokenLineStopsTheListFromBeingMade() {
        #expect(throws: (any Error).self) { try Reported("bad \(Self.a) 5 #1\nbad nonsense\n") }
    }
    @Test func aReportedFileIsCaughtEverywhereButOnlyThatFile() throws {
        let f = try nest.file("evil", "something new"), other = try nest.file("other", "something neW")
        var list = try Reported(""); try list.add(sent(Tip.missed(f, version: "1")), issue: 12)
        // next to Apple's and Elastic's rules, the way the app loads them
        let scanner = try MalwareScanner(rules: [Nest.rules, Data(("rule First { condition: false }\n" + list.rules).utf8)])
        let rule = try #require(try scanner.check(f))
        #expect(try scanner.check(other) == nil)
        #expect(Threat(match: f, rule: rule).name == "Reported malware")
        #expect(scanner.ruleCount == 3)
    }

    @Test func theFormsOnGitHubAskWhatCrowFillsIn() throws {
        let forms = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../.github/ISSUE_TEMPLATE")
        for (name, label, ids) in [("missed", Tip.missedLabel, ["files", "versions"]), ("false-alarm", Tip.flaggedLabel, ["files", "rule", "versions"])] {
            let form = try String(contentsOf: forms.appending(path: name + ".yml"), encoding: .utf8)
            #expect(form.matches(of: /label: (.+)/).first.map { String($0.1) } == label)   // the first answer on the page
            #expect(Array(form.matches(of: /id: (.+)/).map { String($0.1) }.prefix(ids.count)) == ids)
        }
    }

    // MARK: Taking reports from GitHub

    func page(_ issues: String...) -> Data { Data(#"{"data":{"repository":{"issues":{"nodes":[\#(issues.joined(separator: ","))]}}}}"#.utf8) }
    func issue(_ n: Int, _ body: String, edited: String = "null") throws -> String { #"{"number":\#(n),"lastEditedAt":\#(edited),"body":\#(String(decoding: try JSONEncoder().encode(body), as: UTF8.self))}"# }
    @Test func goodReportsAreAddedAndTheRestIsExplained() throws {
        var list = try Reported("")
        let answers = try list.take(page(issue(1, body("\(Self.a) 5")), issue(2, "free money"), issue(3, body("\(Self.b) 6"), edited: #""2026-12-27T10:00:00Z""#)))
        #expect(answers.map(\.issue) == [1, 2, 3]); #expect(answers.map(\.added) == [true, false, false])
        #expect(list.text == "bad \(Self.a) 5 #1\n")
        // these end up in a script, one line per answer
        for answer in answers { #expect(!answer.words.contains { $0.isNewline || $0 == "\t" }); #expect(!answer.words.contains("free money")) }
    }
    @Test func aReportThatIsAlreadyInStillGetsAnAnswer() throws {
        var list = try Reported("bad \(Self.a) 5 #1\n")
        #expect(try list.take(page(issue(1, body("\(Self.a) 5")))).map(\.added) == [true])
        #expect(try list.take(page()).isEmpty)
        #expect(throws: (any Error).self) { try list.take(Data(#"{"errors":[]}"#.utf8)) }
    }
}
