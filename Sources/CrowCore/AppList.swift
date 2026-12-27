import Foundation

/// The apps and tools someone chose, to keep or to take to another Mac. It's written as a Brewfile, so it also works without Crow.
/// Homebrew would run a Brewfile like a program, whoever it comes from. So Crow reads it by itself, and only the plain names in it.
public struct AppList: Equatable, Sendable {
    public fileprivate(set) var sources: [String] = [], packages: [Package] = []
    /// How many lines Crow left alone, because they are about something else or look wrong.
    public private(set) var skipped = 0
    public var isEmpty: Bool { sources.isEmpty && packages.isEmpty }
    /// Everyone but Homebrew that something on it comes from, also if their source is on this Mac already.
    public var strangers: [String] {
        var seen: Set<String> = []
        return (sources + packages.compactMap(\.source)).filter { !$0.lowercased().hasPrefix("homebrew/") && seen.insert($0.lowercased()).inserted }
    }

    public init(from file: URL) throws {
        let limit = 1_000_000, data = try FileHandle(forReadingFrom: file).read(upToCount: limit + 1) ?? Data()
        if data.count <= limit { self.init(String(decoding: data, as: UTF8.self)) } else { self.init("") }
        guard data.count <= limit, sources.count + packages.count <= 2_000 else { throw Brew.Failure(errorDescription: "That file is too big to be a list of apps.") }
        // the question that names them all has to fit on a screen
        guard strangers.joined().count <= 2_000 else { throw Brew.Failure(errorDescription: "Too much on that list comes from outside Homebrew to check it all.") }
    }
    init(_ text: String) {
        var elsewhere: Set<String> = [], seen: Set<String> = []
        func add(_ source: String) { if seen.insert("tap/" + source.lowercased()).inserted { sources.append(source) } }
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty && !line.hasPrefix("#") {
            guard let (_, verb, name, rest) = line.wholeMatch(of: #/(tap|brew|cask)\s+"([^"]{0,200})"\s*(,.*|\#.*)?/#)?.output else { skipped += 1; continue }
            if verb == "tap" {
                // an address can lead anywhere
                if Source.isSafe(String(name)), rest?.hasPrefix(",") != true || rest?.contains(#/^,\s*trusted:/#) == true { add(String(name)) } else { skipped += 1; elsewhere.insert(name.lowercased()) }
            } else {
                let package = Package(kind: verb == "cask" ? .app : .tool, token: String(name))
                guard Package.isSafe(package.token) else { skipped += 1; continue }
                if seen.insert(package.id).inserted { packages.append(package) }
            }
        }
        // without that address, the same name would lead to a stranger on GitHub
        let all = packages.count
        packages.removeAll { elsewhere.contains($0.source?.lowercased() ?? "") }; sources.removeAll { elsewhere.contains($0.lowercased()) }; skipped += all - packages.count
        packages.compactMap(\.source).forEach(add)
    }
}

extension Brewery {
    /// Everything someone chose to install, ready to be saved. Load `housekeeping` first, or it doesn't know the address of a source that has its own.
    public var list: String {
        let known = housekeeping?.sources ?? []
        // an address with a password in it stays here, and so does a source that has none
        let useless = Set(known.filter { $0.isElsewhere && $0.link == nil }.map(\.id))
        let all = (installed ?? []).filter { ($0.wasAskedFor || $0.kind == .app) && Package.isSafe($0.token) && !useless.contains($0.source?.lowercased() ?? "") }.sorted { $0.token.lowercased() < $1.token.lowercased() }
        var taps: [String: String] = [:]
        for source in all.compactMap(\.source) { taps[source.lowercased()] = "tap \"\(source)\"" }
        for source in known where Source.isSafe(source.name) && !useless.contains(source.id) { taps[source.id] = "tap \"\(source.name)\"" + (source.isElsewhere ? ", \"\(source.link ?? "")\"" : "") }
        let lines = taps.sorted { $0.key < $1.key }.map(\.value) + all.filter { $0.kind == .tool }.map { "brew \"\($0.token)\"" } + all.filter { $0.kind == .app }.map { "cask \"\($0.token)\"" }
        return lines.map { $0 + "\n" }.joined()
    }

    /// What a saved list would add to this Mac. Nothing happens until it's given to `restore`.
    public func missing(from file: URL) async throws -> AppList {
        let list = try await Task.detached { try AppList(from: file) }.value
        await loadCatalogue()   // knows the real names, and where the apps go
        if installed == nil { await reload() }
        if housekeeping == nil { await loadHousekeeping() }
        return missing(from: list)
    }
    private func missing(from list: AppList) -> AppList {
        var list = list; let here = Set(housekeeping?.sources?.map(\.id) ?? []), mine = Set(installed?.map(\.id) ?? []), wanted = Set(list.packages.map(\.id))
        let known = Dictionary(everything.filter { wanted.contains($0.id) }.map { ($0.id, $0) }) { first, _ in first }
        list.sources.removeAll { here.contains($0.lowercased()) || $0.lowercased().hasPrefix("homebrew/") }   // Homebrew always knows its own
        list.packages = list.packages.filter { !mine.contains($0.id) }.map { known[$0.id] ?? $0 }
        return list
    }
    /// Adds whatever isn't there yet, one after the other. An app that's there already is taken over, unless it could be somebody else's. Homebrew refuses to install over that one.
    public func restore(_ list: AppList) {
        let list = missing(from: list)
        for source in list.sources { add(Change(.connect, name: source)) }
        for package in list.packages { add(Change(package.app != nil && !package.isBroken && !package.isDoubtful ? .adopt : .install, [package])) }
    }
}
