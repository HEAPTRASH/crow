import Darwin
import Foundation

public enum Processes {
    /// The start time tells a program apart from a later one that got the same number.
    public struct Running: Hashable, Codable, Sendable { public let pid: pid_t; let started: Int }

    /// Every running program except Crow itself.
    public static func list() -> Set<Running> { Set(all().keys).filter { $0.pid != getpid() } }
    static func isPaused(_ program: Running) -> Bool { all()[program]?.state == UInt8(SSTOP) }
    /// The program and everything it started that's still going.
    static func family(of program: Running) -> Set<Running> {
        let all = all(); var family: Set = [program], size = 0
        while family.count > size { size = family.count; let pids = Set(family.map(\.pid)); family.formUnion(all.filter { pids.contains($0.value.parent) }.keys) }
        return family.intersection(all.keys)
    }

    private struct Info { let state: UInt8, parent: pid_t }
    private static func all() -> [Running: Info] {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0 else { return [:] }
        size += size / 8   // room for programs that start in between
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&query, 3, &table, &size, nil, 0) == 0 else { return [:] }
        // a zombie has ended, only its parent hasn't noticed yet
        return Dictionary(table.prefix(size / MemoryLayout<kinfo_proc>.stride).filter { Int32($0.kp_proc.p_stat) != SZOMB }.map {
            (Running(pid: $0.kp_proc.p_pid, started: $0.kp_proc.p_starttime.tv_sec * 1_000_000 + Int($0.kp_proc.p_starttime.tv_usec)),
             Info(state: UInt8(bitPattern: $0.kp_proc.p_stat), parent: $0.kp_eproc.e_ppid))
        }) { first, _ in first }
    }

    static func path(_ pid: pid_t) -> String? {
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
        return length > 0 ? String(decoding: path[..<length], as: UTF8.self) : nil
    }

    /// The program itself and, for shells and the like, the script it was told to run.
    static func files(_ program: Running) -> [URL] {
        guard let main = path(program.pid).map({ URL(filePath: $0) }) else { return [] }
        guard main.lastPathComponent.wholeMatch(of: #/(sh|bash|zsh|dash|ksh|csh|tcsh|osascript|perl|ruby|node|php|[Pp]ython[\d.]*)/#) != nil else { return [main] }
        var folder = proc_vnodepathinfo()
        _ = proc_pidinfo(program.pid, PROC_PIDVNODEPATHINFO, 0, &folder, Int32(MemoryLayout<proc_vnodepathinfo>.size))
        let current = withUnsafeBytes(of: folder.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let script = arguments(program.pid).dropFirst().filter { !$0.hasPrefix("-") }.lazy.map { URL(filePath: $0, relativeTo: URL(filePath: current, directoryHint: .isDirectory)).absoluteURL }.first {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isFolder) && !isFolder.boolValue
        }
        return [main] + (script.map { [$0.canonical] } ?? [])
    }
    /// What each program was told to do, as text for the behaviour rules.
    // shortcut: a program that turns itself into another one between two looks is judged by the first, watch for exec events if that ever matters
    static func stories(_ programs: Set<Running>) -> [(program: Running, story: String, feeders: [Running])] {
        let all = all()
        return programs.compactMap { program in
            guard let info = all[program], case let command = arguments(program.pid), !command.isEmpty else { return nil }
            var feeders: [Running] = [], input = pipe(program.pid, 0)
            let others = input == nil ? [] : all.filter { $0.key != program && $0.value.parent == info.parent }.map(\.key)
            while let pipe = input, let feeder = others.first(where: { !feeders.contains($0) && Self.pipe($0.pid, 1)?.pipe_handle == pipe.pipe_peerhandle }) {
                feeders.insert(feeder, at: 0); input = Self.pipe(feeder.pid, 0)
            }
            return (program, story(command: command.joined(separator: " "), input: pipe(program.pid, 0) == nil ? "other" : "pipe", parent: arguments(info.parent).joined(separator: " "), with: feeders.map { commandLine($0) }), feeders)
        }
    }
    static func commandLine(_ program: Running) -> String { arguments(program.pid).joined(separator: " ") }
    static func story(command: String, input: String, parent: String, with others: [String]) -> String {
        let facts = [("command", command), ("input", input), ("parent", parent)] + others.map { ("with", $0) }
        return "\n" + facts.map { "\($0): \($1.map { $0.isNewline ? " " : String($0) }.joined())\n" }.joined()
    }
    /// The pipe a program reads from (0) or writes to (1), if it is one.
    private static func pipe(_ pid: pid_t, _ end: Int32) -> pipe_info? {
        var pipe = pipe_fdinfo()
        return proc_pidfdinfo(pid, end, PROC_PIDFDPIPEINFO, &pipe, Int32(MemoryLayout<pipe_fdinfo>.size)) > 0 ? pipe.pipeinfo : nil
    }

    /// macOS only answers this for your own programs.
    private static func arguments(_ pid: pid_t) -> [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // layout: argument count, program path, padding zeros, then the arguments
        let rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, maxSplits: max(0, count), omittingEmptySubsequences: false).prefix(max(0, count)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Programs running from this file, or from inside this app.
    static func running(_ file: URL) -> Set<Running> { running([file])[file] ?? [] }
    /// Asks every program only once, however many files there are.
    static func running(_ files: [URL]) -> [URL: Set<Running>] {
        let programs = list().map { ($0, Self.files($0).map(\.path)) }
        return files.reduce(into: [:]) { found, file in
            let path = file.canonical.path
            found[file] = Set(programs.filter { $0.1.contains { $0 == path || $0.hasPrefix(path + "/") } }.map(\.0))
        }
    }

    /// Returns the programs that got the signal. Other users' programs, like the system's, refuse it.
    @discardableResult static func send(_ signal: Int32, to programs: Set<Running>) -> Set<Running> {
        programs.isEmpty ? [] : programs.intersection(list()).filter { kill($0.pid, signal) == 0 }
    }
}
