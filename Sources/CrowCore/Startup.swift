// The "does this start by itself?" rules are ported from KnockKnock's LaunchItems plugin,
// Copyright (c) Objective-See, GPL-3.0, github.com/objective-see/KnockKnock
import Foundation

/// Something that starts with your Mac without being asked.
// shortcut: launch agents switched off in System Settings are still listed; browser extensions and shell startup files aren't looked at
public struct StartupItem: Identifiable, Hashable, Sendable {
    /// Where it was found, for Show in Finder.
    public let source: URL, label: String, program: String, signer: Signer
    public var id: String { "\(source.path)|\(label)" }

    public static let folders = [URL.libraryDirectory.appending(path: "LaunchAgents"), URL(filePath: "/Library/LaunchAgents"), URL(filePath: "/Library/LaunchDaemons")]

    /// Everything on this Mac.
    public static func all() -> [StartupItem] {
        let sorted = all(in: folders) + loginItems(in: URL(filePath: "/private/var/db/com.apple.backgroundtaskmanagement")) + scheduled(crontab())
        return sorted.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    static func all(in folders: [URL]) -> [StartupItem] {
        folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension == "plist" }
            .compactMap(StartupItem.init)
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    init?(plist: URL) {
        guard let data = try? Data(contentsOf: plist), let raw = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], Self.startsByItself(raw) else { return nil }
        let job = Self.lowercased(raw), args = job["programarguments"] as? [String] ?? []
        guard let main = job["program"] as? String ?? args.first else { return nil }
        source = plist
        label = job["label"] as? String ?? plist.deletingPathExtension().lastPathComponent
        // Apple's signature on bash says nothing about the script bash was told to run
        if Signer(of: main) == .apple, args.count > 1 {
            let script = args.dropFirst().first { $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0) }
            program = script ?? args.joined(separator: " ")
            signer = script.map(Signer.init) ?? .nobody
        } else {
            program = main; signer = Signer(of: main)
        }
    }

    private static func lowercased(_ job: [String: Any]) -> [String: Any] {
        Dictionary(job.map { ($0.key.lowercased(), $0.value) }) { first, _ in first }
    }

    static func startsByItself(_ job: [String: Any]) -> Bool {
        let job = lowercased(job)
        if job["disabled"] as? Bool == true { return false }
        if job["runatload"] as? Bool == true || job["startonmount"] as? Bool == true { return true }
        if job["keepalive"] as? Bool == true || job["keepalive"] is [String: Any] { return true }
        if ["startinterval", "startcalendarinterval", "watchpaths", "queuedirectories", "launchevents", "sockets", "machservices"].contains(where: { job[$0] != nil }) { return true }
        return job["runatload"] == nil && job["keepalive"] == nil && job["ondemand"] as? Bool == false
    }

    private init(source: URL, label: String, program: String, signer: Signer) { self.source = source; self.label = label; self.program = program; self.signer = signer }

    /// Commands from your crontab.
    static func scheduled(_ crontab: String) -> [StartupItem] {
        crontab.split(separator: "\n").compactMap { line in
            guard let match = line.wholeMatch(of: #/\s*(?:@\w+|(?:[\d*][\S]*\s+){4}\S+)\s+(.+)/#) else { return nil }
            let command = String(match.1)
            return StartupItem(source: URL(filePath: "/usr/bin/crontab"), label: "Scheduled: \(command)", program: command, signer: .nobody)
        }
    }
    private static func crontab() -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/crontab"); process.arguments = ["-l"]; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    /// Login items and background helpers, from macOS's own database.
    // shortcut: the format is private and changes between macOS versions, an unknown one just adds nothing to the list
    static func loginItems(in folder: URL) -> [StartupItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let items = files.filter { $0.lastPathComponent.hasPrefix("BackgroundItems-v18-") }.flatMap { file -> [StartupItem] in
            guard let data = try? Data(contentsOf: file), let reader = try? NSKeyedUnarchiver(forReadingFrom: data) else { return [] }
            reader.requiresSecureCoding = false
            reader.setClass(LoginItemStore.self, forClassName: "BTMUserStore"); reader.setClass(LoginItemRecord.self, forClassName: "ItemRecord"); reader.setClass(Ignored.self, forClassName: "BTMUserSettings")
            let records = (reader.decodeObject(forKey: "userStore") as? LoginItemStore)?.records ?? []
            return records.compactMap { record in
                // apps, login items, agents and daemons that are switched on; 0x10000 marks the launch agents listed above
                guard record.disposition & 1 != 0, record.type & 0x1E != 0, record.type & 0x10000 == 0, var program = record.program ?? record.url?.path else { return nil }
                // helpers inside an app are stored relative to that app
                if let parent = records.first(where: { $0.identifier == record.container && record.container != nil })?.url?.appending(path: program).path, FileManager.default.fileExists(atPath: parent) { program = parent }
                guard FileManager.default.fileExists(atPath: program) else { return nil }   // deleted apps stay in the database, but can't start
                return StartupItem(source: URL(filePath: program), label: record.name ?? URL(filePath: program).lastPathComponent, program: program, signer: Signer(of: program))
            }
        }
        return items.reduce(into: []) { list, item in if !list.contains(where: { $0.id == item.id }) { list.append(item) } }
    }
}

// Stand-ins for the private classes in that database. Field names from DumpBTM by Objective-See, GPL-3.0.
@objc(CrowLoginItemStore) final class LoginItemStore: NSObject, NSCoding {
    let records: [LoginItemRecord]
    init(records: [LoginItemRecord]) { self.records = records }
    init?(coder: NSCoder) { records = coder.decodeObject(forKey: "records") as? [LoginItemRecord] ?? [] }
    func encode(with coder: NSCoder) { coder.encode(records, forKey: "records") }
}
@objc(CrowLoginItemRecord) final class LoginItemRecord: NSObject, NSCoding {
    let name: String?, url: URL?, program: String?, type: Int, disposition: Int, identifier: String?, container: String?
    init(name: String, url: URL, program: String?, type: Int, disposition: Int, identifier: String, container: String?) { self.name = name; self.url = url; self.program = program; self.type = type; self.disposition = disposition; self.identifier = identifier; self.container = container }
    init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: "name") as? String; url = coder.decodeObject(forKey: "url") as? URL; program = coder.decodeObject(forKey: "executablePath") as? String
        type = coder.decodeInteger(forKey: "type"); disposition = coder.decodeInteger(forKey: "disposition")
        identifier = coder.decodeObject(forKey: "identifier") as? String; container = coder.decodeObject(forKey: "container") as? String
    }
    func encode(with coder: NSCoder) {
        coder.encode(name, forKey: "name"); coder.encode(url, forKey: "url"); coder.encode(program, forKey: "executablePath"); coder.encode(type, forKey: "type"); coder.encode(disposition, forKey: "disposition")
        coder.encode(identifier, forKey: "identifier"); coder.encode(container, forKey: "container")
    }
}
@objc(CrowIgnored) private final class Ignored: NSObject, NSCoding { init?(coder: NSCoder) {}; func encode(with coder: NSCoder) {} }
