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
    public var needs: [String] = []
    /// How often people installed it in the last 30 days.
    public var popularity = 0

    public init(kind: Kind, token: String, name: String) { self.kind = kind; self.token = token; self.name = name }
    public var id: String { "\(kind.rawValue)/\(token)" }
    public var canUpdate: Bool { isOutdated && !isPinned }
    /// Who else it comes from, if not from Homebrew.
    public var source: String? { let parts = token.split(separator: "/"); return parts.count == 3 ? parts[..<2].joined(separator: "/") : nil }

    /// Names come from the internet and end up in a command, so nothing that looks like an option, a path or a link gets through.
    var isSafe: Bool { token.wholeMatch(of: #/([A-Za-z0-9][A-Za-z0-9_.\-]*/[A-Za-z0-9][A-Za-z0-9_.\-]*/)?[a-z0-9][a-z0-9+\-.@_]*/#) != nil }

    /// Whether one of the open apps, given by their paths, is this one.
    public func isOpen(_ open: Set<String>) -> Bool {
        guard let path = app?.path else { return false }   // shortcut: Homebrew doesn't say where installer packages put their apps, so those never count as open
        return app?.pathExtension == "app" ? open.contains(path) : open.contains { $0.hasPrefix(path + "/") }
    }
    /// Homebrew says it's here, but the app is gone or empty.
    public var isBroken: Bool { app.map { (try? FileManager.default.contentsOfDirectory(atPath: $0.path))?.isEmpty ?? true } ?? false }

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

    private static func webPage(_ text: String?) -> URL? { text.flatMap(URL.init).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil } }

    private struct Formula: Decodable {
        struct Versions: Decodable { let stable: String? }
        struct Copy: Decodable { struct Need: Decodable { let full_name: String }; let version: String; let installed_on_request: Bool?; let runtime_dependencies: [Need]? }
        let full_name: String, desc: String?, homepage: String?, versions: Versions, installed: [Copy]?, pinned: Bool?, outdated: Bool?, disabled: Bool?
        var package: Package {
            var it = Package(kind: .tool, token: full_name, name: full_name.split(separator: "/").last.map(String.init) ?? full_name)
            it.about = desc ?? ""; it.version = versions.stable ?? ""; it.homepage = webPage(homepage)
            it.isPinned = pinned == true; it.isOutdated = outdated == true
            if let copy = installed?.last { it.installed = copy.version; it.wasAskedFor = copy.installed_on_request != false; it.needs = copy.runtime_dependencies?.map(\.full_name) ?? [] }
            return it
        }
    }
    private struct Cask: Decodable {
        let full_token: String, name: [String], desc: String?, homepage: String?, version: String, installed: String?, bundle_short_version: String?
        let auto_updates: Bool?, pinned: Bool?, outdated: Bool?, disabled: Bool?, artifacts: [Artifact]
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
            return it
        }
    }
    /// One step of an installer. Each has a single key that says what it does, and its own idea of what comes after it.
    private struct Artifact: Decodable {
        struct Key: CodingKey { let stringValue: String; var intValue: Int? { nil }; init(stringValue: String) { self.stringValue = stringValue }; init?(intValue _: Int) { nil } }
        struct Installer: Decodable { struct Script: Decodable { let sudo: Bool? }; let script: Script? }
        struct Removal: Decodable { let keys: [String]; init(from decoder: Decoder) throws { keys = try decoder.container(keyedBy: Key.self).allKeys.map(\.stringValue) } }
        let app: String?, needsAdmin: Bool
        init(from decoder: Decoder) throws {
            let all = try decoder.container(keyedBy: Key.self)
            func has(_ name: String) -> Bool { all.contains(Key(stringValue: name)) }
            func list<T: Decodable>(_ name: String, of _: T.Type) -> [T] { (try? all.decode([T].self, forKey: Key(stringValue: name))) ?? [] }
            app = has("app") || has("suite") ? try? all.decode(String.self, forKey: Key(stringValue: "target")) : nil
            needsAdmin = has("pkg") || has("keyboard_layout") || list("installer", of: Installer.self).contains { $0.script?.sudo == true }
                || list("uninstall", of: Removal.self).contains { !Set($0.keys).isDisjoint(with: ["pkgutil", "delete", "kext"]) }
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
