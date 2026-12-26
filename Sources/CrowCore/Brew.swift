import Foundation
import Observation
import os

/// Something to ask Homebrew for.
public struct Change: Hashable, Sendable {
    public enum Verb: Sendable { case install, adopt, update, repair, uninstall }
    public let verb: Verb, packages: [Package]
    public init(_ verb: Verb, _ packages: [Package]) { self.verb = verb; self.packages = packages }

    /// Nothing if a name looks wrong. Homebrew takes apps and tools in separate commands. Without force, it leaves older versions of a tool behind.
    var arguments: [String]? {
        guard let kind = packages.first?.kind, packages.allSatisfy({ $0.kind == kind && $0.isSafe }) else { return nil }
        let command = switch verb { case .install, .adopt: "install"; case .update: "upgrade"; case .repair: "reinstall"; case .uninstall: "uninstall" }
        return [command, kind == .app ? "--cask" : "--formula"] + (verb == .adopt ? ["--adopt"] : []) + (verb == .uninstall && kind == .tool ? ["--force"] : []) + ["--"] + packages.map(\.token)
    }
}

public enum Step: Equatable, Sendable {
    /// Nothing on the Mac has changed yet, so it can still be stopped. The number is how much is done, from 0 to 1.
    case downloading(Double?)
    case changing
}

/// Makes sense of what Homebrew draws in a terminal.
struct Screen {
    private(set) var step = Step.downloading(nil), problem: String?, wantedPassword = false
    private var rest = Data(), sizes: [Substring: (done: Double, all: Double)] = [:]

    mutating func read(_ data: Data) -> Step {
        rest += data
        // text comes in pieces, so leave whatever follows the last line or control code for next time
        guard let cut = rest.lastIndex(where: { [0x0A, 0x0D, 0x1B].contains($0) }) else { return step }
        let text = String(decoding: rest[..<cut], as: UTF8.self).replacing(#/\u{1B}\[[0-9;]*m/#, with: "").replacing(#/\u{1B}\[[0-9;?]*[A-Za-z]/#, with: "\n")
        rest = Data(rest[cut...])
        for line in text.split(whereSeparator: \.isNewline) { read(line) }
        return step
    }
    private mutating func read(_ line: Substring) {
        if line.hasPrefix("==> ") {
            // only what surely comes before the first change. Anything else might already be one, and stopping halfway can lose an app
            if line.firstMatch(of: #/^==> (Trusted|Downloading|Fetching|Would|Auto-updat|Upgrading \d+ outdated)/#) == nil { step = .changing }
        } else if line.hasPrefix("Uninstalling ") { step = .changing   // for tools, it leaves the arrow out
        } else if line.hasPrefix("Error: ") { problem = String(line.dropFirst(7))   // the last one is written for people, the first can be a stack of commands
        } else if line.hasPrefix("sudo: "), line.contains("password") { wantedPassword = true
        } else if step != .changing, let match = line.firstMatch(of: #/(\S+ \S+) \([^)]*\).*?([\d.]+)([KMG]?)B/([\d.]+)([KMG]?)B/#) {
            func bytes(_ number: Substring, _ unit: Substring) -> Double { (Double(number) ?? 0) * (["K": 1e3, "M": 1e6, "G": 1e9][unit] ?? 1) }
            sizes[match.1] = (bytes(match.2, match.3), bytes(match.4, match.5))
            let all = sizes.values.reduce(0) { $0 + $1.all }
            step = .downloading(all > 0 ? min(1, sizes.values.reduce(0) { $0 + $1.done } / all) : nil)
        }
    }
}

/// Runs Homebrew. It never goes through a shell, and there is nothing it could wait for an answer from.
public struct Brew: Sendable {
    public struct Failure: LocalizedError { public let errorDescription: String? }
    let program: URL
    /// Asks for the password when an installer needs one. `sudo` starts it and reads the answer, so Crow never sees it.
    let helper: URL?
    var extra: [String: String] = [:]
    public init(program: URL, helper: URL?) { self.program = program; self.helper = helper }

    public static func find(helper: URL?) -> Brew? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }.map { Brew(program: URL(filePath: $0), helper: helper) }
    }
    var prefix: URL { program.deletingLastPathComponent().deletingLastPathComponent() }

    func installed() async throws -> [Package] { try Package.installed(from: try await read(["info", "--json=v2", "--installed"])) }
    /// Fetches Homebrew's newest list of versions.
    func refresh() async throws { _ = try await read(["update"]) }

    private func process(_ arguments: [String], for what: String = "") -> Process {
        let process = Process()
        process.executableURL = program; process.arguments = arguments; process.currentDirectoryURL = .homeDirectory
        process.standardInput = FileHandle.nullDevice
        var environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "TERM": "xterm-256color",
                           "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ASK": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_COLOR": "1", "HOMEBREW_CROW_ASKS": what]
        environment["SUDO_ASKPASS"] = helper?.path
        process.environment = environment.merging(extra) { $1 }
        return process
    }

    private func read(_ arguments: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async {
                answer.resume(with: Result {
                    let process = process(arguments), output = Pipe()
                    process.standardOutput = output; process.standardError = FileHandle.nullDevice
                    try process.run()
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else { throw Failure(errorDescription: "Homebrew didn’t answer. Typing “brew doctor” in Terminal shows what’s wrong with it.") }
                    return data
                })
            }
        }
    }

    /// Cancelling only works while nothing has changed yet. After that it finishes what it started.
    func run(_ change: Change, heard: @escaping @Sendable (Step) -> Void) async throws {
        guard let arguments = change.arguments else { throw Failure(errorDescription: "Crow doesn’t trust that name.") }
        let isStopped = OSAllocatedUnfairLock(initialState: false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { answer in
                DispatchQueue.global(qos: .userInitiated).async {
                    answer.resume(with: Result { try follow(process(arguments, for: change.packages.map(\.name).formatted(.list(type: .and))), about: change.packages, heard: heard) { isStopped.withLock { $0 } } })
                }
            }
        } onCancel: { isStopped.withLock { $0 = true } }
    }

    /// Homebrew only shows how far it is when it thinks someone is looking at a terminal, so give it one.
    private func follow(_ process: Process, about packages: [Package], heard: (Step) -> Void, isStopped: () -> Bool) throws {
        var terminal: Int32 = -1, inside: Int32 = -1, size = winsize(ws_row: 50, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&terminal, &inside, nil, nil, &size) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(terminal) }
        let output = FileHandle(fileDescriptor: inside, closeOnDealloc: true)
        process.standardOutput = output; process.standardError = output
        do { defer { try? output.close() }; try process.run() }

        var screen = Screen(), last: Step?, buffer = [UInt8](repeating: 0, count: 65_536), wasStopped = false
        while true {
            var ready = pollfd(fd: terminal, events: Int16(POLLIN), revents: 0)
            let isOver = !process.isRunning, count = poll(&ready, 1, isOver ? 0 : 200) > 0 ? Darwin.read(terminal, &buffer, buffer.count) : 0
            if count > 0 {
                let step = screen.read(Data(buffer[..<count]))
                if step != last { heard(step); last = step }
            } else if isOver || count < 0 { break }   // something it left running may keep the terminal open
            if !wasStopped, isStopped(), screen.step != .changing { process.interrupt(); wasStopped = true }
        }
        process.waitUntilExit(); _ = screen.read(Data("\n".utf8))
        if process.terminationStatus == 0 { return }
        if wasStopped { throw CancellationError() }
        if screen.wantedPassword { throw Failure(errorDescription: "It needs your password to go on, so it stopped.") }
        if screen.problem?.contains("App Management") == true { throw Failure(errorDescription: "macOS didn’t let Crow change that app. Turn on Crow under Full Disk Access in System Settings, then try again.") }
        if screen.problem?.contains("different from the one being installed") == true { throw Failure(errorDescription: "Homebrew has another version than you do. Move your copy to the Trash, then install it here.") }
        let problem = screen.problem.map { text in packages.count == 1 && text.hasPrefix(packages[0].token + ": ") ? String(text.dropFirst(packages[0].token.count + 2)) : text }
        throw Failure(errorDescription: problem ?? "Homebrew stopped with error \(process.terminationStatus).")
    }
}

/// What Homebrew has put on this Mac, and what it's busy with. Homebrew has no lock for apps, so changes go one after the other.
@MainActor @Observable public final class Brewery {
    public private(set) var isMissing = false
    public private(set) var installed: [Package]?
    public private(set) var catalogue: [Package] = []
    public private(set) var catalogueProblem: String?
    /// The first one is running.
    public private(set) var queue: [Change] = []
    public private(set) var step: Step?
    /// Gets everything a change put on the Mac, so it can be scanned.
    @ObservationIgnored public var onArrival: ([URL]) -> Void = { _ in }
    @ObservationIgnored public var onProblem: (String) -> Void = { _ in }
    @ObservationIgnored private(set) var job: Task<Void, Never>?
    @ObservationIgnored private var current: Task<Void, Error>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var lastLoad = Date.distantPast
    /// The last look for new versions failed.
    public private(set) var isOutOfTouch = false
    private let find: @Sendable () -> Brew?, source: Catalogue
    public init(find: @escaping @Sendable () -> Brew?, catalogue: Catalogue = Catalogue()) { self.find = find; source = catalogue }

    public func reload() async {
        guard let brew = find() else { isMissing = true; installed = nil; return }
        isMissing = false
        do { installed = try await brew.installed() } catch { onProblem(error.localizedDescription) }
    }
    /// Shows what's here at once, then looks for new versions. At most once an hour, unless asked.
    public func refresh(force: Bool = false) async {
        await reload()
        guard let brew = find(), queue.isEmpty, !isRefreshing, force || Date.now.timeIntervalSince(lastRefresh) > 3600 else { return }
        isRefreshing = true; defer { isRefreshing = false }
        do { try await brew.refresh(); lastRefresh = .now; isOutOfTouch = false } catch { isOutOfTouch = true; if force { onProblem(error.localizedDescription) } }
        await reload()   // also when it failed: one dead source is enough for that, and the rest may have arrived
    }
    /// Gets called for every letter someone types, and `Catalogue` itself keeps the list for a day.
    public func loadCatalogue() async {
        guard Date.now.timeIntervalSince(lastLoad) > 3600 else { return }
        lastLoad = .now
        do { catalogue = try await Task.detached { [source] in try await source.load() }.value; catalogueProblem = nil } catch { catalogueProblem = error.localizedDescription; lastLoad = .distantPast }
    }

    public var updates: [Package] { installed?.filter(\.canUpdate) ?? [] }
    public func onThisMac(_ package: Package) -> Package? { installed?.first { $0.id == package.id } }
    public func isBusy(_ package: Package) -> Bool { queue.contains { $0.packages.contains { $0.id == package.id } } }
    public var canStop: Bool { !queue.isEmpty && step != .changing }

    /// shortcut: an app opened while its update waits in line still gets it. Homebrew asks it to quit first. Check again in `work` if that bothers anyone.
    /// Leaves out open apps, apps someone deleted, and anything from outside Homebrew, which people should look at one by one.
    public func updateAll(except open: Set<String>) {
        let ready = updates.filter { $0.source == nil && !isBusy($0) }, tools = ready.filter { $0.kind == .tool }
        if !tools.isEmpty { add(Change(.update, tools)) }
        for app in ready where app.kind == .app && !app.isOpen(open) && !app.isBroken { add(Change(.update, [app])) }
    }
    public func add(_ change: Change) {
        guard change.arguments != nil, !change.packages.contains(where: isBusy) else { return }
        queue.append(change)
        if job == nil { job = Task { await work(); job = nil } }
    }
    public func drop(_ change: Change) { if change != queue.first { queue.removeAll { $0 == change } } }
    /// For when Crow quits. Homebrew would lose its terminal halfway through a change, and maybe the app with it.
    public func finishUp() async { queue.removeSubrange(min(1, queue.count)...); stop(); if !queue.isEmpty { await job?.value } }
    public func stop() {
        guard canStop else { return }
        // Homebrew hasn't been asked yet while Crow is still looking for new versions
        if let current { current.cancel() } else { queue.removeFirst() }
    }

    private func work() async {
        while isRefreshing, !queue.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        if installed == nil, !queue.isEmpty { await reload() }
        guard let brew = find() else { queue = []; return }
        while let change = queue.first {
            let before = installed.map { Dictionary($0.map { ($0.id, $0.installed ?? "") }) { $1 } }
            let run = Task { try await brew.run(change) { step in DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in if self?.queue.first == change { self?.step = step } } } } }
            current = run
            do { try await run.value } catch is CancellationError {} catch { onProblem("\(change.packages.map(\.name).formatted(.list(type: .and))): \(error.localizedDescription)") }
            step = .changing   // too late to stop while Crow looks at the result
            await reload()
            // also when it failed: part of it may have arrived. What was asked for always counts, because a new build can have the same version
            let new = (installed ?? []).filter { package in change.packages.contains { $0.id == package.id } || before.map { $0[package.id] != package.installed } ?? false }
            if !new.isEmpty { onArrival(new.flatMap { package -> [URL] in
                if package.kind == .tool { return [brew.prefix.appending(path: "Cellar/\(package.name)/\(package.installed ?? "")")] }
                // commands and installers have no app, and stay in Homebrew's own folder
                return [package.app, brew.prefix.appending(path: "Caskroom/\(package.token.split(separator: "/").last ?? "")")].compactMap(\.self)
            }) }
            queue.removeFirst(); step = nil; current = nil
        }
    }
}
