import Foundation
import Observation

/// One file or folder that could go.
public struct Clutter: Identifiable, Hashable, Sendable {
    public let url: URL, size: Int64
    public var id: URL { url }
}
public struct Junk: Identifiable, Sendable {
    public enum Kind: CaseIterable, Sendable { case caches, logs, developer, installers, trash }
    public let kind: Kind, items: [Clutter]
    public var id: Kind { kind }
    public var size: Int64 { items.reduce(0) { $0 + $1.size } }
}
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let url: URL, id: String
    public var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Finds what can go and gets rid of it. Looking never changes anything, and links are never followed.
/// Only things apps rebuild by themselves are deleted. Anything the user made or downloaded goes to the Trash.
public struct Cleaner: Sendable {
    let home: URL, appFolders: [URL]
    let trash: @Sendable (URL) throws -> Void
    public init(home: URL = .homeDirectory, appFolders: [URL] = [URL(filePath: "/Applications"), .homeDirectory.appending(path: "Applications")],
                trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.home = home.canonical; self.appFolders = appFolders; self.trash = trash
    }

    // MARK: Junk

    /// Kept even though they sit among the caches: system ones, and things nobody would get back by themselves.
    private static let precious: Set = ["cloudkit", "familycircle", "geoservices", "passkit", "gamekit", "ms-playwright", "ms-playwright-go", "jetbrains", "codex", "org.crowapp.crow"]
    /// Rebuilt or downloaded again when needed. The app that uses each one must be closed.
    private static let developer = [("Library/Developer/Xcode/DerivedData", "com.apple.dt.Xcode"), ("Library/Developer/Xcode/iOS DeviceSupport", "com.apple.dt.Xcode"),
                                    ("Library/Developer/CoreSimulator/Caches", "com.apple.iphonesimulator"), (".npm/_cacache", ""), (".gradle/caches", "")]

    /// `running` holds the names and bundle IDs of open apps, whose files are left alone.
    public func look(running: Set<String>, now: Date = .now) async -> [Junk] {
        let open = running.map { $0.lowercased() }
        func isIdle(_ url: URL) -> Bool {
            let name = url.lastPathComponent.lowercased()
            return !name.hasPrefix("com.apple.") && !Self.precious.contains(name)
                && !open.contains { $0 == name || $0.hasPrefix(name + " ") || $0.hasPrefix(name + ".") || name.hasPrefix($0 + ".") || $0.split(separator: ".").contains(name[...]) }
        }
        let found: [(Junk.Kind, [URL])] = [
            (.caches, contents("Library/Caches").filter { isIdle($0) && !hasHistory($0) }),
            (.logs, contents("Library/Logs").filter(isIdle)),
            (.developer, Self.developer.filter { !running.contains($0.1) }.map { home.appending(path: $0.0) }.filter(isReal)),
            (.installers, contents("Downloads").filter { ["dmg", "pkg", "mpkg", "xip", "iso"].contains($0.pathExtension.lowercased()) && now.timeIntervalSince($0.lastChange) > 30 * 86_400 }),
            (.trash, contents(".Trash")),
        ]
        var junk: [Junk] = []
        for (kind, urls) in found {
            let items = await measured(urls)
            if !items.isEmpty { junk.append(Junk(kind: kind, items: items)) }
        }
        return junk
    }

    public struct Result: Sendable { public var freed: Int64 = 0, trashed: Int64 = 0; public var failed: [URL] = [] }
    public func clean(_ junk: [Junk]) async -> Result {
        var result = Result()
        for pile in junk {
            for item in pile.items {
                do {
                    // someone may have swapped a folder for a link since we looked
                    guard isReal(item.url) else { throw CocoaError(.fileNoSuchFile) }
                    if pile.kind == .installers { try trash(item.url); result.trashed += item.size } else { try FileManager.default.removeItem(at: item.url); result.freed += item.size }
                } catch { result.failed.append(item.url) }
            }
        }
        return result
    }

    /// Everything directly inside a folder of the user's, unless a link leads somewhere else.
    private func contents(_ path: String) -> [URL] {
        let folder = home.appending(path: path)
        guard isReal(folder) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0 != ".DS_Store" }.map { folder.appending(path: $0) }
            .filter { path == ".Trash" || (try? FileManager.default.destinationOfSymbolicLink(atPath: $0.path)) == nil }
    }
    private func isReal(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && url.deletingLastPathComponent().canonical.path == url.deletingLastPathComponent().path && (info.st_mode & S_IFMT != S_IFLNK || url.path.hasPrefix(home.path + "/.Trash/"))
    }
    /// JetBrains editors and Android Studio keep your undo history in their cache folder.
    private func hasHistory(_ folder: URL) -> Bool {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        while let url = all.nextObject() as? URL {
            if url.lastPathComponent == "LocalHistory" { return true }
            if all.level >= 3 { all.skipDescendants() }
        }
        return false
    }

    private func measured(_ urls: [URL]) async -> [Clutter] {
        await withTaskGroup(of: Clutter.self) { group in
            for url in urls { group.addTask { Clutter(url: url, size: Self.size(url)) } }
            return await group.reduce(into: []) { $0.append($1) }.filter { $0.size > 0 }.sorted { $0.size > $1.size }
        }
    }
    /// Space used on disk, by everything inside.
    public static func size(_ url: URL) -> Int64 {
        guard let path = strdup(url.path) else { return 0 }
        defer { free(path) }
        var paths = [path, nil], total: Int64 = 0
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(walk) }
        while !Task.isCancelled, let entry = fts_read(walk) { if Int32(entry.pointee.fts_info) != FTS_DP, let info = entry.pointee.fts_statp { total += Int64(info.pointee.st_blocks) * 512 } }
        return total
    }

    // MARK: Uninstalling

    /// Apps that can be removed. Leaves out Apple's, Crow itself, and anything whose ID could match more than its own files.
    public func apps() -> [InstalledApp] {
        let files = FileManager.default
        return appFolders.flatMap { folder -> [URL] in
            let top = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return top.flatMap { $0.pathExtension == "app" ? [$0] : ((try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "app" } }
        }
        .compactMap { url in
            // some installers put a shortcut next to the real app, and removing only that would leave the app behind
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else { return nil }
            guard let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist")), let id = info["CFBundleIdentifier"] as? String,
                  id.wholeMatch(of: #/[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+/#) != nil, !id.hasPrefix("com.apple."), id != "org.crowapp.Crow" else { return nil }
            return InstalledApp(url: url, id: id)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Settings, caches and data that belong to this app and no other.
    public func leftovers(of app: InstalledApp) -> [Clutter] {
        let others = apps().filter { $0.url.canonical != app.url.canonical }
        if others.contains(where: { $0.id == app.id }) { return [] }   // another copy still needs them
        func isMine(_ name: String) -> Bool {
            func has(_ id: String) -> Bool { name == id || name.hasPrefix(id + ".") }
            return has(app.id) && !others.contains { $0.id.count > app.id.count && has($0.id) }
        }
        let byName = !others.contains { $0.name == app.name }
        return ["Application Support", "Caches", "Logs", "Preferences", "Containers", "Group Containers", "Application Scripts", "HTTPStorages", "WebKit", "Saved Application State", "Cookies", "LaunchAgents"].flatMap { folder in
            contents("Library/" + folder).filter { url in
                let name = url.lastPathComponent
                if folder == "Group Containers" { return isMine(name.replacing(#/^([A-Z0-9]{10}|group)\./#, with: "")) }
                return isMine(name) || (byName && name == app.name && ["Application Support", "Caches", "Logs"].contains(folder))
            }
        }
        .map { Clutter(url: $0, size: Self.size($0)) }
    }

    /// Moves the app and then its files to the Trash. Returns what wouldn't go.
    public func uninstall(_ app: InstalledApp, with files: [Clutter]) -> [URL] {
        do { try trash(app.url) } catch { return [app.url] }
        return files.map(\.url).filter { url in isReal(url) && (try? trash(url)) == nil }
    }

    // MARK: Big files

    /// The user's own big files, largest first. Skips hidden files, ~/Library, and what's inside apps and photo libraries.
    public func bigFiles(over limit: Int64 = 100_000_000) async -> [Clutter] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey]
        guard let all = FileManager.default.enumerator(at: home, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [Clutter] = []; let library = home.appending(path: "Library").path
        while !Task.isCancelled, let url = all.nextObject() as? URL {
            if url.path == library { all.skipDescendants(); continue }
            if let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true, let size = info.totalFileAllocatedSize, size >= limit { found.append(Clutter(url: url, size: Int64(size))) }
        }
        return Array(found.sorted { $0.size > $1.size }.prefix(100))
    }
    /// Moves one of the user's own files to the Trash.
    public func discard(_ item: Clutter) throws { try trash(item.url) }
}

/// Where the user is in tidying up.
@MainActor @Observable public final class Tidy {
    public enum Step: Sendable { case start, looking, found([Junk]), cleaning, done(Cleaner.Result) }
    public private(set) var step = Step.start
    /// Ticked by default: only what no one will miss.
    public var picked: Set<Junk.Kind> = [.caches, .logs]
    public let cleaner: Cleaner
    public init(_ cleaner: Cleaner = Cleaner()) { self.cleaner = cleaner }

    public func look(running: Set<String>) async { step = .looking; step = .found(await cleaner.look(running: running)) }
    /// `running` again, because an app may have been opened since.
    public func clean(running: Set<String>) async {
        guard case .found(let junk) = step else { return }
        step = .cleaning
        let still = Set(await cleaner.look(running: running).flatMap(\.items).map(\.url))
        step = .done(await cleaner.clean(junk.filter { picked.contains($0.kind) }.map { Junk(kind: $0.kind, items: $0.items.filter { still.contains($0.url) }) }))
    }
    public func startOver() { step = .start }
}
