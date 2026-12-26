import Foundation

/// Looks inside disk images by mounting a private, read-only, hidden copy.
// shortcut: hdiutil is deprecated from macOS 27, switch to `diskutil image attach` once older systems are dropped
public enum DiskImage {
    private static let prefix = "crow-image-"
    private static let oneAtATime = NSLock()

    static func isOne(_ file: URL, _ fd: Int32, _ size: off_t) -> Bool {
        if ["dmg", "iso"].contains(file.pathExtension.lowercased()) { return true }
        var end = [UInt8](repeating: 0, count: 4)
        return size >= 512 && pread(fd, &end, 4, size - 512) == 4 && end == Array("koly".utf8)
    }

    /// The first rule that anything inside matches.
    static func search(_ image: URL, check: (URL) -> String?) throws -> String? {
        let work = FileManager.default.temporaryDirectory.appending(path: "\(prefix)\(getpid())-\(UUID().uuidString)")
        let copy = work.appending(path: "copy.dmg"), mounts = work.appending(path: "mounts")
        try FileManager.default.createDirectory(at: mounts, withIntermediateDirectories: true)
        defer { unlink(copy.path); rmdir(mounts.path); rmdir(work.path) }   // never recursive: a stuck mount must not be walked into
        // a copy costs nothing on APFS, and the user may open the original at any moment
        try FileManager.default.copyItem(at: image, to: copy)
        guard try run("isencrypted", copy.path).contains("NO") else { throw MalwareScanner.Failure(errorDescription: "It needs a password.") }

        oneAtATime.lock(); defer { oneAtATime.unlock() }
        _ = try run("attach", "-readonly", "-nobrowse", "-noautoopen", "-noverify", "-mountrandom", mounts.path, copy.path)
        let volumes = (try? FileManager.default.contentsOfDirectory(at: mounts, includingPropertiesForKeys: nil)) ?? []
        defer { for volume in volumes { _ = try? run("detach", "-force", volume.path) } }
        guard !volumes.isEmpty else { throw MalwareScanner.Failure(errorDescription: "It didn’t open.") }
        let walker = Walker(volumes, skipping: [])
        while !Task.isCancelled, case let files = walker.next(64), !files.isEmpty {
            for file in files { if let hit = check(file) { return hit } }
        }
        return nil
    }

    /// Closes images that were still open when Crow quit or crashed. Call it before the first scan.
    public static func cleanUp(in folder: URL = FileManager.default.temporaryDirectory) {
        func inside(_ folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        for work in inside(folder) where work.lastPathComponent.hasPrefix(prefix) {
            // the number says whose it is, and another copy of Crow may still be busy with it
            if let owner = pid_t(work.lastPathComponent.dropFirst(prefix.count).prefix { $0 != "-" }), kill(owner, 0) == 0 { continue }
            let mounts = work.appending(path: "mounts")
            for volume in inside(mounts) { _ = try? run("detach", "-force", volume.path) }
            unlink(work.appending(path: "copy.dmg").path); rmdir(mounts.path); rmdir(work.path)
        }
    }

    static func leftovers() -> Bool {
        let temporary = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        return temporary.contains { $0.hasPrefix("\(prefix)\(getpid())-") }
    }

    private static func run(_ arguments: String...) throws -> String {
        let process = Process(), output = Pipe(), input = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil"); process.arguments = arguments
        process.standardOutput = output; process.standardError = FileHandle.nullDevice; process.standardInput = input
        // some images ask to accept a licence. Answer before it starts: writing to a program that has already ended would kill Crow
        try? input.fileHandleForWriting.write(contentsOf: Data("Y\n".utf8))
        try process.run()
        try? input.fileHandleForWriting.close()
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timeout)
        let text = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit(); timeout.cancel()
        return String(decoding: text, as: UTF8.self)
    }
}
