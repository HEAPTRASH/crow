import Foundation
import Testing
@testable import CrowCore

/// A throwaway folder with a one-rule scanner, so tests never need real malware.
final class Nest: Sendable {
    let dir: URL
    static let bug = "crow-test-bug"
    init() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "crow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.dir = dir.canonical
    }
    deinit {
        _ = try? FileManager.default.removeItem(at: dir)
    }
    @discardableResult func file(_ path: String, _ text: String = "hello", mode: Int = 0o644) throws -> URL {
        let url = dir.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        return url
    }
    static let rules = Data(#"rule XProtect_MACOS_ADLOAD_TEST { strings: $a = "\#(Nest.bug)" condition: $a and filesize < 1MB }"#.utf8)
    func scanner(unpackLimit: Int = 1 << 30) throws -> MalwareScanner { try MalwareScanner(rules: [Nest.rules], unpackLimit: unpackLimit) }
    /// Runs a command line tool inside the nest.
    @discardableResult func run(_ tool: String, _ args: String...) throws -> Int32 {
        let p = Process(); p.executableURL = URL(filePath: tool); p.arguments = args; p.currentDirectoryURL = dir
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); return p.terminationStatus
    }
    var quarantine: Quarantine { Quarantine(folder: dir.appending(path: "jail")) }
    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
