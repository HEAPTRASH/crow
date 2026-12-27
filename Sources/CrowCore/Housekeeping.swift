import Foundation

/// A program that Homebrew can keep running in the background.
public struct Service: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        /// Or waiting for the hour it's meant to run at.
        case running
        case off
        /// It stopped by itself, with this exit code. A crash leaves none.
        case failed(Int?)
        /// Someone set it up with `sudo`. Homebrew can't see whether it runs, and starting it here would run it twice.
        case administered
    }
    public let name: String, state: State
    /// Starts whenever someone logs in.
    public let startsAtLogin: Bool
    /// Where it writes down what goes wrong. Might not exist yet.
    public let log: URL?
    public var id: String { name }

    /// Reads `brew services info --all --json`, which prints nothing at all when there are none.
    static func list(from json: Data) throws -> [Service] {
        struct Entry: Decodable { let name: String, status: String?, exit_code: Int?, user: String?, schedulable: Bool?, registered: Bool?, log_path: String?, error_log_path: String? }
        if json.isEmpty { return [] }
        return try JSONDecoder().decode([Entry].self, from: json).map { entry in
            let state: State = switch entry.status {
            case "started", "scheduled": .running
            case "error": .failed(entry.exit_code)
            // also what Homebrew says about one that's still waiting for its first hour
            case "other", "unknown": entry.schedulable == true ? .running : .failed(nil)
            default: entry.user == "root" && entry.registered == true ? .administered : .off
            }
            return Service(name: entry.name, state: state, startsAtLogin: entry.registered == true, log: (entry.error_log_path ?? entry.log_path).flatMap { $0.hasPrefix("/") ? URL(filePath: $0) : nil })
        }
    }
}

/// A place other than Homebrew itself that apps and tools come from. Nobody at Homebrew checks what's in there.
public struct Source: Identifiable, Hashable, Sendable {
    public let name: String, apps: [Package], tools: [Package]
    /// It isn't where its name says, but at an address of its own, if that's known.
    public let isElsewhere: Bool
    let address: String?
    /// The address, unless there's a password in it or it only leads somewhere on this Mac.
    public var link: String? { address.flatMap { $0.wholeMatch(of: #/(https:\/\/|git@)[A-Za-z0-9:\/._~+\-]+/#) != nil ? $0 : nil } }
    public var id: String { name.lowercased() }

    /// As strict as for packages: exactly `someone/something`, and nothing that could be an option, a path or a link.
    static func isSafe(_ name: String) -> Bool { name.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9_.\-]*/[A-Za-z0-9][A-Za-z0-9_.\-]*/#) != nil }

    /// Reads `brew tap-info --json --installed`, without the ones that belong to Homebrew.
    static func list(from json: Data) throws -> [Source] {
        struct Entry: Decodable { let name: String, official: Bool?, formula_names: [String]?, cask_tokens: [String]?, remote: String?, custom_remote: Bool? }
        func packages(_ kind: Package.Kind, _ names: [String]?) -> [Package] { (names ?? []).map { Package(kind: kind, token: $0) } }
        return try JSONDecoder().decode([Entry].self, from: json).filter { $0.official != true }.map {
            Source(name: $0.name, apps: packages(.app, $0.cask_tokens), tools: packages(.tool, $0.formula_names), isElsewhere: $0.custom_remote == true, address: $0.remote)
        }
    }
}

/// What a clean-up would throw out.
public struct CleanUp: Hashable, Sendable {
    /// The way Homebrew writes it, like `82MB`. The helpers aren't counted.
    public private(set) var size: String?
    /// Tools that came along with something that's gone by now.
    public private(set) var helpers: [String] = []
    public var isEmpty: Bool { size == nil && helpers.isEmpty }

    /// Reads `brew cleanup --dry-run`. The helpers are in the middle, one on each line.
    init(from text: String) {
        var isListing = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.contains(#/Would autoremove \d+ unneeded formula/#) { isListing = true; continue }
            isListing = isListing && Package.isSafe(String(line))
            if isListing { helpers.append(String(line)) } else if let match = line.firstMatch(of: #/would free approximately (\S+) of/#) { size = String(match.1) }
        }
    }
}

/// How Homebrew itself is doing. Whatever it couldn't say is missing.
public struct Housekeeping: Sendable {
    public var services: [Service]?, sources: [Source]?, cleanUp: CleanUp?

    /// Splits up what `brew doctor` found. Before the first one, it only tells people not to worry.
    static func findings(in text: String) -> [String] {
        text.split(separator: #/(?m)^(Warning|Error): /#, omittingEmptySubsequences: false).dropFirst().map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}
