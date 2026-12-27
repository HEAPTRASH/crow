import Foundation

/// An app or a command line tool that Homebrew knows.
public struct Package: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case app, tool }
    public let kind: Kind
    /// What Homebrew calls it. Anything that isn't from Homebrew itself has its source in front, like `someone/tap/name`.
    public let token: String
    public let name: String
    public var about = "", version = ""
    public var homepage: URL?
    /// Its installer needs an administrator.
    public var asksPassword = false
    /// It updates itself, so it can be handed over to Homebrew at any version.
    public var updatesItself = false
    /// Some come as a folder full of apps.
    public var app: URL?
    /// The version on this Mac.
    public var installed: String?
    public var isOutdated = false, isPinned = false, wasAskedFor = true
    /// What has to be there for it to work.
    public var needs: [String] = []
    /// When it was put on this Mac.
    /// shortcut: for apps, Homebrew mistakes its own UTC time for local time, so this can be some hours off. Read its receipt if anyone ever needs more than the day.
    public var arrived: Date?
    /// What Homebrew wants people to know about it.
    public var note: String?
    /// Homebrew stopped offering it, so there won't be any more updates. Or it will stop, and until then all is as before. Mostly it says why.
    public var isRetired = false, isRetiring = false, reason: String?
    /// What a wipe deletes besides the app, the way Homebrew writes it: with `~` and wildcards. Only known for what's on this Mac.
    var belongings: [String] = []
    /// Homebrew needs an administrator for some of those.
    public private(set) var wipeAsksPassword = false
    /// Names that give away the ID of the app, mostly of its settings files. Only known for apps that update themselves.
    var ids: [String] = []
    /// How often people installed it in the last 30 days.
    public var popularity = 0

    public init(kind: Kind, token: String, name: String) { self.kind = kind; self.token = token; self.name = name }
    /// For when the token is all there is to know.
    init(kind: Kind, token: String) { self.init(kind: kind, token: token, name: token.split(separator: "/").last.map(String.init) ?? token) }
    /// In small letters, because Homebrew writes the names of other sources now one way, now another.
    public var id: String { "\(kind.rawValue)/\(token.lowercased())" }
    public var canUpdate: Bool { isOutdated && !isPinned }
    /// Who else it comes from, if not from Homebrew.
    public var source: String? { let parts = token.split(separator: "/"); return parts.count == 3 ? parts[..<2].joined(separator: "/") : nil }

    /// Names come from the internet and end up in a command, so nothing that looks like an option, a path or a link gets through.
    static func isSafe(_ token: String) -> Bool { token.wholeMatch(of: #/([A-Za-z0-9][A-Za-z0-9_.\-]*/[A-Za-z0-9][A-Za-z0-9_.\-]*/)?[a-z0-9][a-z0-9+\-.@_]*/#) != nil }

    /// Whether one of the open apps, given by their paths, is this one.
    public func isOpen(_ open: Set<String>) -> Bool {
        guard let path = app?.path else { return false }   // shortcut: Homebrew doesn't say where installer packages put their apps, so those never count as open
        return app?.pathExtension == "app" ? open.contains(path) : open.contains { $0.hasPrefix(path + "/") }
    }
    /// Homebrew says it's here, but the app is gone or empty.
    public var isBroken: Bool { app.map { (try? FileManager.default.contentsOfDirectory(atPath: $0.path))?.isEmpty ?? true } ?? false }

    /// There's an app in its place that could be somebody else's. Homebrew never looks if this one updates itself, and the next update would replace the other app.
    public var isDoubtful: Bool {
        guard updatesItself, let app, !isBroken else { return false }
        guard let id = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleIdentifier"] as? String, id.contains(".") else { return true }
        return !ids.contains { ".\($0).".replacing("*", with: ".").contains(".\(id.lowercased()).") }
    }

    /// The settings and files of this app that are there right now and that a wipe would delete, each only once.
    /// Whatever Homebrew's list says, the home folder and its Library never count as belonging to one app.
    /// shortcut: `**` only looks one folder deep, like `*`, so the count can miss a file or two. Walk the folders once more than a handful of apps use it.
    public func leftovers(home: URL = .homeDirectory) -> [URL] {
        let library = home.path.lowercased() + "/library/"
        let found = belongings.flatMap { path -> [String] in
            let path = path.replacing(#/^~(?=\/|$)/#, with: home.path)
            guard path.hasPrefix("/"), !path.split(separator: "/").contains(where: { [".", ".."].contains($0) }) else { return [] }   // Homebrew skips these too
            var all = glob_t(); defer { globfree(&all) }
            guard glob(path, GLOB_BRACE | GLOB_NOSORT, nil, &all) == 0 else { return [] }
            return (0..<Int(all.gl_pathc)).compactMap { all.gl_pathv[$0].map { "/" + String(cString: $0).split(separator: "/").joined(separator: "/") } }
        }
        return Crow.topmost(Set(found.filter { !library.hasPrefix($0.lowercased() + "/") && $0 != "/" }.map { URL(filePath: $0) })).sorted { $0.path < $1.path }
    }

    /// `leftovers` and how big they are. Doesn't wait forever: nothing if they can't be found in time, and no size if adding them up takes too long.
    /// shortcut: made-up wildcards can keep a thread busy for longer than that, because `glob` can't be stopped. Walk the folders here once that's more than an odd app from an odd source.
    public func remains(within limit: Duration = .seconds(2)) async -> (files: [URL], bytes: Int64?) {
        let files = await Self.inTime(limit) { leftovers() } ?? []
        return (files, await Self.inTime(limit) { files.reduce(0) { $0 + Cleaner.size($1) } })
    }
    private static func inTime<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () -> T) async -> T? {
        let (answers, answer) = AsyncStream.makeStream(of: T?.self)
        let worker = Task.detached { answer.yield(work()) }, clock = Task { try? await Task.sleep(for: limit); answer.yield(nil) }
        defer { worker.cancel(); clock.cancel() }
        return await answers.first { _ in true } ?? nil
    }

    /// Apps that are here already and that Homebrew could keep up to date from now on. It only takes over the exact version it has itself, unless the app updates itself.
    static func adoptable(in catalogue: [Package], beside installed: [Package]) -> [Package] {
        let ids = Set(installed.map(\.id)), places = Set(installed.compactMap(\.app?.path)), files = FileManager.default
        let found = catalogue.filter { package in
            guard package.kind == .app, let app = package.app, app.pathExtension == "app", !ids.contains(package.id), !places.contains(app.path), !package.isBroken,
                  // the App Store looks after its own
                  !files.fileExists(atPath: app.path + "/Contents/_MASReceipt") else { return false }
            return package.updatesItself ? !package.isDoubtful : NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String == package.version
        }
        // the beta and the real thing often go to the same place
        func rank(_ package: Package) -> (Int, Int) { (package.token.contains("@") ? 1 : 0, -package.popularity) }
        return Dictionary(grouping: found) { $0.app?.path }.values.compactMap { $0.min { rank($0) < rank($1) } }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Reading Homebrew's lists

    /// Reads `brew info --json=v2 --installed`.
    static func installed(from json: Data) throws -> [Package] {
        struct Both: Decodable { let formulae: [Formula], casks: [Cask] }
        let both = try JSONDecoder().decode(Both.self, from: json)
        return both.casks.map(\.package) + both.formulae.map(\.package)
    }
    /// Reads the public lists of everything there is, without what Homebrew refuses to install.
    static func catalogue(casks: Data, tools: Data, counts: [Data]) throws -> [Package] {
        struct Counts: Decodable { struct Count: Decodable { let count: String }; let formulae: [String: [Count]] }
        let read = JSONDecoder(), counts = try counts.map { try read.decode(Counts.self, from: $0).formulae }
        let apps = try read.decode([Cask].self, from: casks).filter { $0.disabled != true }.map(\.package)
        let tools = try read.decode([Formula].self, from: tools).filter { $0.disabled != true }.map(\.package)
        return zip([apps, tools], counts).flatMap { all, counts in
            all.map { var package = $0; package.popularity = Int(counts[$0.token]?.first?.count.replacing(",", with: "") ?? "") ?? 0; return package }
        }
    }
    /// The best matches first. Without words, the apps most people install.
    public static func search(_ words: String, in all: [Package]) -> [Package] {
        let query = words.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !query.isEmpty else { return Array(all.filter { $0.kind == .app }.sorted { $0.popularity > $1.popularity }.prefix(50)) }
        let parts = query.split(separator: " ")
        let found = all.compactMap { package -> (package: Package, place: Int)? in
            let names = [package.name.lowercased(), package.token.lowercased()], text = names.joined(separator: " ") + " " + package.about.lowercased()
            guard parts.allSatisfy({ text.contains($0) }) else { return nil }
            // "chrome" means Google Chrome, not everything that happens to start with it
            return (package, names.contains(query) ? 0 : names.contains { " \($0)".replacing("-", with: " ").contains(" " + query) } ? 1 : names.contains { $0.contains(query) } ? 2 : 3)
        }
        return found.sorted { ($0.place, -$0.package.popularity) < ($1.place, -$1.package.popularity) }.prefix(100).map(\.package)
    }

    /// Homebrew has a word for each common reason. Anything else is written by hand, to follow the word "because".
    private static func reason(_ code: String?) -> String? {
        switch code {
        case "discontinued", "repo_archived": "Its makers closed the project."
        case "unmaintained": "Nobody looks after it any more."
        case "deprecated_upstream": "Its makers replaced it with something else."
        case "unsupported": "Its makers don’t support it any more."
        case "repo_removed", "no_longer_available": "Its makers took it down."
        case "unreachable": "Its website often doesn’t answer."
        case "moved_to_mas": "It’s only in the App Store now."
        case "fails_gatekeeper_check": "It doesn’t pass Apple’s safety check."
        case "no_longer_meets_criteria": "It no longer fits Homebrew’s rules."
        case "no_license": "Its makers don’t say who may use it."
        case "does_not_build": "Homebrew can’t build it any more."
        case "versioned_formula": "It’s an old version."
        case "checksum_mismatch": "Its download changed after it came out, and nobody knows why."
        default: code.map { "Homebrew’s reason: \($0)." }
        }
    }
    private mutating func describe(_ note: String?, isRetired: Bool, _ why: String?, isRetiring: Bool, _ whySoon: String?) {
        // tools leave Homebrew's own folder open, because it's not the same on every Mac
        #if arch(arm64)
        let folder = "/opt/homebrew"
        #else
        let folder = "/usr/local"
        #endif
        let text = note?.replacing("$HOMEBREW_PREFIX", with: folder).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.note = text.isEmpty ? nil : text
        self.isRetired = isRetired; self.isRetiring = isRetiring && !isRetired
        reason = isRetired ? Self.reason(why) : isRetiring ? Self.reason(whySoon) : nil
    }
    private static func webPage(_ text: String?) -> URL? { text.flatMap(URL.init).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil } }

    private struct Formula: Decodable {
        struct Versions: Decodable { let stable: String? }
        struct Copy: Decodable { struct Need: Decodable { let full_name: String }; let version: String; let time: Double?; let installed_on_request: Bool?; let runtime_dependencies: [Need]? }
        let full_name: String, desc: String?, homepage: String?, versions: Versions, installed: [Copy]?, pinned: Bool?, outdated: Bool?
        let dependencies: [String]?, caveats: String?, disabled: Bool?, deprecated: Bool?, disable_reason: String?, deprecation_reason: String?
        var package: Package {
            var it = Package(kind: .tool, token: full_name)
            it.about = desc ?? ""; it.version = versions.stable ?? ""; it.homepage = webPage(homepage)
            it.isPinned = pinned == true; it.isOutdated = outdated == true
            it.describe(caveats, isRetired: disabled == true, disable_reason, isRetiring: deprecated == true, deprecation_reason)
            it.needs = dependencies ?? []
            if let copy = installed?.last {
                it.installed = copy.version; it.wasAskedFor = copy.installed_on_request != false; it.needs = copy.runtime_dependencies?.map(\.full_name) ?? []
                it.arrived = copy.time.map(Date.init(timeIntervalSince1970:))
            }
            return it
        }
    }
    private struct Cask: Decodable {
        let full_token: String, name: [String], desc: String?, homepage: String?, version: String, installed: String?, bundle_short_version: String?
        let auto_updates: Bool?, pinned: Bool?, outdated: Bool?, artifacts: [Artifact]
        let installed_time: Double?, depends_on: [String: Words]?, caveats: String?, disabled: Bool?, deprecated: Bool?, disable_reason: String?, deprecation_reason: String?
        var package: Package {
            // some versions carry a build number that means nothing to people: 1.6.4,4620199824064512
            func short(_ version: String) -> String { String(version.prefix { $0 != "," }) }
            // the beta of an app has the same name as the app
            let edition = full_token.split(separator: "@").dropFirst().first?.replacing("-", with: " "), title = name.first ?? full_token
            var it = Package(kind: .app, token: full_token, name: edition.map { title.localizedCaseInsensitiveContains($0) ? title : "\(title) (\($0))" } ?? title)
            it.about = desc ?? ""; it.version = short(version); it.homepage = webPage(homepage)
            it.installed = installed.map { bundle_short_version ?? short($0) }   // apps that update themselves are ahead of what Homebrew wrote down
            it.isPinned = pinned == true; it.isOutdated = outdated == true; it.updatesItself = auto_updates == true
            it.app = artifacts.lazy.compactMap(\.app).first.map { URL(filePath: $0) }; it.asksPassword = artifacts.contains { $0.needsAdmin }
            it.describe(caveats, isRetired: disabled == true, disable_reason, isRetiring: deprecated == true, deprecation_reason)
            it.needs = ["formula", "cask"].flatMap { depends_on?[$0]?.all ?? [] }
            if it.updatesItself { it.ids = artifacts.flatMap(\.ids) }
            if installed != nil { it.arrived = installed_time.map(Date.init(timeIntervalSince1970:)); it.leaves(artifacts) }
            return it
        }
    }
    private mutating func leaves(_ steps: [Artifact]) { belongings = steps.flatMap(\.belongings); wipeAsksPassword = steps.contains(where: \.wipeNeedsAdmin) }
    /// Homebrew writes down how to uninstall an app when it arrives, and sticks to that. Its newest list can say something else by now.
    mutating func read(receipt: Data) {
        struct Receipt: Decodable { let uninstall_artifacts: [Artifact]? }
        guard let steps = (try? JSONDecoder().decode(Receipt.self, from: receipt))?.uninstall_artifacts, !steps.isEmpty else { return }
        leaves(steps); asksPassword = asksPassword || steps.contains(where: \.needsAdmin)
    }
    /// Homebrew writes a list of one without the list. Anything else in its place doesn't matter here.
    private struct Words: Decodable {
        let all: [String]
        init(from decoder: Decoder) throws { let value = try decoder.singleValueContainer(); all = (try? value.decode([String].self)) ?? (try? value.decode(String.self)).map { [$0] } ?? [] }
    }
    /// One step of an installer. Each has a single key that says what it does, and its own idea of what comes after it.
    private struct Artifact: Decodable {
        struct Key: CodingKey { let stringValue: String; var intValue: Int? { nil }; init(stringValue: String) { self.stringValue = stringValue }; init?(intValue _: Int) { nil } }
        struct Installer: Decodable { struct Script: Decodable { let sudo: Bool? }; let script: Script? }
        let app: String?, needsAdmin: Bool, wipeNeedsAdmin: Bool, belongings: [String], ids: [String]
        init(from decoder: Decoder) throws {
            let all = try decoder.container(keyedBy: Key.self)
            func has(_ name: String) -> Bool { all.contains(Key(stringValue: name)) }
            func list<T: Decodable>(_ name: String, of _: T.Type) -> [T] { (try? all.decode([T].self, forKey: Key(stringValue: name))) ?? [] }
            app = has("app") || has("suite") ? try? all.decode(String.self, forKey: Key(stringValue: "target")) : nil
            let removal = list("uninstall", of: [String: Words].self), zap = list("zap", of: [String: Words].self)
            func asks(_ steps: [[String: Words]]) -> Bool { steps.contains { !Set($0.keys).isDisjoint(with: ["pkgutil", "delete", "kext"]) } }
            func words(_ steps: [[String: Words]], _ keys: [String]) -> [String] { steps.flatMap { step in keys.flatMap { step[$0]?.all ?? [] } } }
            needsAdmin = has("pkg") || has("keyboard_layout") || list("installer", of: Installer.self).contains { $0.script?.sudo == true }
                || asks(removal)
            wipeNeedsAdmin = asks(zap)
            belongings = words(zap, ["trash", "delete"])
            ids = words(removal + zap, ["quit", "trash", "delete"]).map { ($0 as NSString).lastPathComponent.lowercased() }.filter { $0.contains(/[^.]\./) }
        }
    }
}

/// Everything Homebrew can install. The public lists are big, so Crow keeps the few parts it shows for a day.
public struct Catalogue: Sendable {
    let file: URL, get: @Sendable (URL) async throws -> Data
    public init(file: URL = .cachesDirectory.appending(path: "org.crowapp.Crow/homebrew.plist"), get: @escaping @Sendable (URL) async throws -> Data = Self.download) { self.file = file; self.get = get }

    public static func download(_ url: URL) async throws -> Data {
        let (data, answer) = try await URLSession.shared.data(from: url)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
    public func load(now: Date = .now) async throws -> [Package] {
        let saved = try? PropertyListDecoder().decode([Package].self, from: Data(contentsOf: file))
        if let saved, now.timeIntervalSince(file.lastChange) < 86_400 { return saved }
        do {
            let site = URL(string: "https://formulae.brew.sh/api/")!
            async let casks = get(site.appending(path: "cask.json")), tools = get(site.appending(path: "formula.json"))
            async let appCounts = get(site.appending(path: "analytics/cask-install/homebrew-cask/30d.json")), toolCounts = get(site.appending(path: "analytics/install-on-request/homebrew-core/30d.json"))
            let fresh = try await Package.catalogue(casks: casks, tools: tools, counts: [appCounts, toolCounts])
            let writer = PropertyListEncoder(); writer.outputFormat = .binary
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? writer.encode(fresh).write(to: file, options: .atomic)
            return fresh
        } catch { if let saved { return saved }; throw error }
    }
}
