import Foundation

/// A report for whoever keeps the bug list. Crow only fills in the form: it opens in the browser, and the user sends it or doesn't.
/// It never says what a file is called, where it is or whose it is.
public enum Tip {
    // the first question of each form in .github/ISSUE_TEMPLATE, word for word
    static let missedLabel = "Fingerprint of what Crow missed", flaggedLabel = "Fingerprint of what Crow flagged by mistake"
    static let most = 20

    public static func missed(_ file: URL, version: String) throws -> URL {
        guard let program = program(file) else { throw MalwareScanner.Failure(errorDescription: "Pick a file or an app, not a folder.") }
        // many apps can share one launcher, so whoever confirms this has to know there's more to it
        return try form("missed", files: [program], rule: nil, version, program != file.canonical ? ", main program of an app" : "")
    }
    public static func falseAlarm(_ threat: Threat, version: String) throws -> URL {
        let files = threat.matches.filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.isEmpty { throw MalwareScanner.Failure(errorDescription: "The file is gone.") }
        return try form("false-alarm", files: files, rule: threat.rule, version)
    }
    /// About what a program does. Its command can hold private things, so only the rule is named.
    public static func falseAlarm(rule: String, version: String) throws -> URL { try form("false-alarm", files: [], rule: rule, version) }

    /// The file itself, or an app's main program if that's really inside the app.
    public static func program(_ file: URL) -> URL? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) else { return nil }
        guard isFolder.boolValue else { return file.canonical }
        return Bundle(url: file)?.executableURL.map(\.canonical).flatMap { $0.path.hasPrefix(file.canonical.path + "/") ? $0 : nil }
    }

    private static func form(_ template: String, files: [URL], rule: String?, _ version: String, _ note: String = "") throws -> URL {
        let prints = try files.prefix(most).map { "\(try MalwareScanner.fingerprint($0)) \(try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)" }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var link = URLComponents(string: "https://github.com/HEAPTRASH/crow/issues/new")!
        link.queryItems = [.init(name: "template", value: template + ".yml"), .init(name: "files", value: prints.joined(separator: "\n")),
                           .init(name: "versions", value: "Crow \(version), macOS \(system.majorVersion).\(system.minorVersion)\(note)")] + (rule.map { [.init(name: "rule", value: $0)] } ?? [])
        return link.url!
    }
}

/// BugList/reported.txt: what people reported and somebody confirmed. One line per file: bad or fine, fingerprint, size and the report's number.
public struct Reported {
    private var lines: [String]
    private static func read(_ line: String) -> (isBad: Bool, fingerprint: Substring, size: Substring)? {
        line.wholeMatch(of: #/(bad|fine) ([0-9a-f]{64}) ([1-9][0-9]{0,11}) \#[0-9]+/#).map { ($0.1 == "bad", $0.2, $0.3) }
    }

    public init(_ text: String) throws {
        lines = text.split(separator: "\n").map(String.init)
        for line in lines where !line.hasPrefix("#") && Self.read(line) == nil { throw MalwareScanner.Failure(errorDescription: "Can’t read this line: \(line)") }
    }
    public var text: String { lines.map { $0 + "\n" }.joined() }
    private var entries: [(isBad: Bool, fingerprint: Substring, size: Substring)] { lines.compactMap(Self.read) }

    /// Files Crow must leave alone, whichever rule they match.
    public var fine: Set<String> { Set(entries.filter { !$0.isBad }.map { String($0.fingerprint) }) }
    /// The size comes first, so Crow only takes the fingerprint of files that could be the one.
    public var rules: String {
        let bad = entries.filter(\.isBad)
        return bad.isEmpty ? "" : "import \"hash\"\n" + bad.map { "rule Reported_\($0.fingerprint)_\($0.size) { condition: filesize == \($0.size) and hash.sha256(0, filesize) == \"\($0.fingerprint)\" }\n" }.joined()
    }

    /// Reads a report the way GitHub shows it. Whoever confirmed it only saw the page, so the fingerprints have to be the very first
    /// thing on it: anything before or between them could be hidden text that says something else.
    mutating func add(_ body: String, issue: Int) throws {
        let body = body.replacing("\r\n", with: "\n")
        guard let form = body.prefixMatch(of: #/### ([^\n]+)\n\n([0-9a-f \n]+)\n\n### /#), [Tip.missedLabel, Tip.flaggedLabel].contains(String(form.1)) else {
            throw MalwareScanner.Failure(errorDescription: "It has no fingerprint where the form puts it, so somebody has to look at it by hand.")
        }
        let files = form.2.split(separator: "\n", omittingEmptySubsequences: false).map { $0.wholeMatch(of: #/([0-9a-f]{64}) ([1-9][0-9]{0,11})/#) }
        guard files.count <= Tip.most, files.allSatisfy({ $0 != nil }) else { throw MalwareScanner.Failure(errorDescription: "Its fingerprints aren’t the way Crow writes them.") }
        let isBad = form.1 == Tip.missedLabel
        guard !isBad || files.allSatisfy({ Int($0!.2)! <= MalwareScanner.maxSize }) else { throw MalwareScanner.Failure(errorDescription: "The file is over 200 MB, and Crow doesn’t match files that big.") }
        for file in files.compactMap({ $0 }) {
            // the latest verdict wins. A second size stays next to the first, because one of them may be made up
            lines.removeAll { $0.hasPrefix("\(isBad ? "fine" : "bad") \(file.1) ") }
            let start = "\(isBad ? "bad" : "fine") \(file.1) \(file.2) #"
            if !lines.contains(where: { $0.hasPrefix(start) }) { lines.append(start + "\(issue)") }
        }
    }

    public struct Answer { public let issue: Int, added: Bool, words: String }
    /// Goes through GitHub's list of confirmed reports.
    public mutating func take(_ page: Data) throws -> [Answer] {
        struct Page: Decodable {
            struct Data: Decodable { let repository: Repository }
            struct Repository: Decodable { let issues: Issues }
            struct Issues: Decodable { let nodes: [Issue] }
            struct Issue: Decodable { let number: Int, body: String, lastEditedAt: String? }
            let data: Data
        }
        return try JSONDecoder().decode(Page.self, from: page).data.repository.issues.nodes.map { issue in
            do {
                // it may have said something else when it was confirmed
                if issue.lastEditedAt != nil { throw MalwareScanner.Failure(errorDescription: "It was edited after it was sent.") }
                try add(issue.body, issue: issue.number)
                return Answer(issue: issue.number, added: true, words: "Thank you! This is on the bug list now. Every Crow picks it up within about four hours.")
            } catch { return Answer(issue: issue.number, added: false, words: "This couldn’t be added automatically. \(error.localizedDescription)") }
        }
    }
}
