import Foundation

public struct Threat: Identifiable, Hashable, Codable, Sendable {
    /// What gets locked up: the whole app when the bad file is inside one.
    public let file: URL
    public let rule: String
    /// The files that actually matched.
    public var matches: [URL]
    public var id: URL { file }

    public init(file: URL, rule: String) {
        self.file = file; self.rule = rule; matches = [file]
    }

    init(match: URL, rule: String) {
        file = match.outermostApp ?? match; self.rule = rule; matches = [match]
    }

    public var name: String { family?.name ?? publicRule?.name ?? "Known Mac malware" }
    public var what: String { family?.what ?? publicRule?.what ?? "It’s on Apple’s list of Mac malware" }

    /// Files people reported have rules of their own. Elastic's rules are named like MacOS_Trojan_Metasploit_6cab0ec0.
    private var publicRule: (name: String, what: String)? {
        if rule.hasPrefix("Reported_") { return ("Reported malware", "Somebody else who uses Crow found it") }
        let parts = rule.split(separator: "_")
        guard parts.count >= 4, ["macos", "multi"].contains(parts[0].lowercased()) else { return nil }
        let what = switch parts[1] {
        case "Infostealer", "Creddump": "Steals passwords and other private data"
        case "Trojan", "Backdoor": "Lets attackers control your Mac"
        case "Cryptominer": "Uses your Mac to make money for someone else"
        case "Ransomware": "Locks your files and asks for money"
        case "Virus": "Fills your Mac with ads or spreads itself"
        case "Hacktool", "AttackSimulation": "A hacking tool. Fine if you installed it yourself"
        default: "It’s on Elastic’s list of malware"
        }
        return (parts[2..<(parts.count - 1)].joined(separator: " "), what)
    }

    private var family: (name: String, what: String)? {
        Self.families.first { rule.uppercased().contains($0.code) }.map { ($0.name, $0.what) }
    }

    // Apple's codenames, decoded with github.com/SentineLabs/XProtect-Malware-Families
    private static let families: [(code: String, name: String, what: String)] = [
        ("EICAR", "Harmless test file", "Made for testing antivirus apps"),
        ("AMOS", "Atomic Stealer", "Steals saved passwords and crypto wallets"),
        ("INFOSTEALER_ATOMIC", "Atomic Stealer", "Steals saved passwords and crypto wallets"),
        ("ODYSSEY", "Odyssey Stealer", "Steals saved passwords and crypto wallets"),
        ("BANSHEE", "Banshee Stealer", "Steals saved passwords and crypto wallets"),
        ("KEYSTEAL", "KeySteal", "Steals what’s in your keychain"),
        ("DUBROBBER", "XCSSET", "Spreads through Xcode projects and steals data"),
        ("BONZAI", "BlueNoroff malware", "Lets attackers control your Mac"),
        ("DAILYDUMPLING", "ChillyHell", "Lets attackers control your Mac"),
        ("KERANGER", "KeRanger", "Locks your files and asks for money"),
        ("ADLOAD", "Adload", "Fills your browser with ads"),
        ("MISOMAGIC", "Adload", "Fills your browser with ads"),
        ("MISOMESA", "Adload", "Fills your browser with ads"),
        ("PIRRIT", "Pirrit", "Fills your browser with ads"),
        ("BUNDLORE", "Bundlore", "Installs adware along with other apps"),
        ("GENIEO", "Genieo", "Takes over your browser’s search"),
    ]
}

extension URL {
    /// The app this file belongs to, not counting helper apps tucked inside it.
    public var outermostApp: URL? {
        pathComponents.firstIndex { $0.hasSuffix(".app") }.map { URL(filePath: NSString.path(withComponents: Array(pathComponents[...$0]))) }
    }
}
