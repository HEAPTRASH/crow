import Foundation

public struct Captive: Identifiable, Codable, Sendable {
    public let id: UUID
    public let threat: Threat
    public let caught: Date
    /// The original permissions, put back on restore.
    let mode: UInt16
    /// Set when it took an administrator to remove it, so it takes one to put it back.
    var owner: Owner?
    struct Owner: Codable, Sendable { let user: UInt32, group: UInt32 }
}

/// Each captive gets its own cell: a folder with the file (stripped of every permission) and a note on where it came from.
public struct Quarantine: Sendable {
    public let folder: URL
    /// Runs a shell command after asking for an administrator's password.
    public var asAdmin: (@Sendable (String) throws -> Void)?
    public init(folder: URL) { self.folder = folder }

    private func home(_ c: Captive) -> URL { folder.appending(path: c.id.uuidString) }
    func cell(_ c: Captive) -> URL { home(c).appending(path: "locked") }

    public func captives() -> [Captive] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { try? JSONDecoder().decode(Captive.self, from: Data(contentsOf: $0.appending(path: "info.json"))) }
            .sorted { $0.caught > $1.caught }
    }

    @discardableResult public func lock(_ threat: Threat, stopping running: [pid_t] = [], at date: Date = .now) throws -> Captive {
        let files = FileManager.default
        var info = stat()
        guard lstat(threat.file.path, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var captive = Captive(id: UUID(), threat: threat, caught: date, mode: info.st_mode & 0o7777)
        try files.createDirectory(at: home(captive), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            try JSONEncoder().encode(captive).write(to: home(captive).appending(path: "info.json"))   // before the move, so nothing is ever lost track of
            do { try files.moveItem(at: threat.file, to: cell(captive)) } catch let error as CocoaError where error.code == .fileWriteNoPermission && asAdmin != nil {
                // copied as you, so all the administrator does is delete the original
                try files.copyItem(at: threat.file, to: cell(captive))
                captive.owner = .init(user: info.st_uid, group: info.st_gid)
                try JSONEncoder().encode(captive).write(to: home(captive).appending(path: "info.json"))
                let path = quoted(threat.file)
                let stop = running.isEmpty ? "" : "/bin/kill -9 \(running.map(String.init).joined(separator: " ")); "
                do {
                    try asAdmin?("\(stop)/usr/bin/chflags -R nouchg,noschg \(path); /bin/rm -rf \(path)")
                    if lstat(threat.file.path, &info) == 0 { throw error }
                } catch { try? files.removeItem(at: cell(captive)); throw error }
            }
            do { try setMode(0, cell(captive)) } catch { if captive.owner == nil { try files.moveItem(at: cell(captive), to: threat.file) }; throw error }
        } catch {
            if (try? files.attributesOfItem(atPath: cell(captive).path)) == nil { try? files.removeItem(at: home(captive)) }
            throw error
        }
        return captive
    }

    /// Puts a file back where it was. Throws, and keeps it locked, if something else is there now.
    public func release(_ c: Captive) throws {
        let file = c.threat.file; var info = stat()
        try setMode(c.mode, cell(c))
        do {
            guard lstat(file.path, &info) != 0 else { throw CocoaError(.fileWriteFileExists) }
            if let owner = c.owner, let asAdmin {
                try asAdmin("/bin/mkdir -p \(quoted(file.deletingLastPathComponent())) && /bin/cp -Rp \(quoted(cell(c))) \(quoted(file)) && /usr/sbin/chown -R \(owner.user):\(owner.group) \(quoted(file))")
                guard lstat(file.path, &info) == 0 else { throw CocoaError(.fileWriteUnknown) }
            } else {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: cell(c), to: file)
            }
        } catch { try? setMode(0, cell(c)); throw error }
        try FileManager.default.removeItem(at: home(c))
    }

    public func delete(_ c: Captive) throws {
        try setMode(0o700, cell(c))
        try FileManager.default.removeItem(at: home(c))
    }

    public func purge(now: Date = .now) {
        for c in captives() where now.timeIntervalSince(c.caught) > 30 * 86_400 { try? delete(c) }
    }

    private func quoted(_ file: URL) -> String { "'" + file.path.replacing("'", with: "'\\''") + "'" }
    private func setMode(_ mode: UInt16, _ url: URL) throws {
        guard lchmod(url.path, mode) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}
