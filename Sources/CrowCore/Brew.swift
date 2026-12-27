import Foundation
import Observation
import os

/// Something to ask Homebrew for.
public struct Change: Hashable, Sendable {
    public enum Verb: Sendable {
        case install, adopt, update, repair, uninstall
        /// Uninstalls an app and deletes its settings and files too.
        case wipe
        /// Stays at its version until it's released.
        case keep, release
        /// A background service, from now on and whenever someone logs in.
        case start, stop
        /// Another source of apps and tools.
        case connect, disconnect
        /// Throws out old versions, downloads and helpers nothing needs.
        case tidy
    }
    public let verb: Verb, packages: [Package]
    /// The service or the source, for the verbs that aren't about packages.
    public let name: String?
    public init(_ verb: Verb, _ packages: [Package]) { self.verb = verb; self.packages = packages; name = nil }
    public init(_ verb: Verb, name: String? = nil) { self.verb = verb; self.name = name; packages = [] }

    /// What it's about, for people.
    public var what: String { name ?? (verb == .tidy ? "Clean-up" : packages.map(\.name).formatted(.list(type: .and))) }
    /// Crow ignores a change with a name that looks wrong. Lets a button know before someone clicks it.
    public var isValid: Bool { arguments != nil }

    /// Nothing if a name looks wrong. Homebrew takes apps and tools in separate commands. Without force, it leaves older versions of a tool behind, and can't finish with an app once a first try got stuck halfway.
    var arguments: [String]? {
        switch verb {
        // a plain start fails for a service that stopped working, and a restart is fine with one that's off
        case .start, .stop: return name.flatMap { Package.isSafe($0) ? ["services", verb == .start ? "restart" : "stop", $0] : nil }
        case .connect, .disconnect: return name.flatMap { Source.isSafe($0) ? [verb == .connect ? "tap" : "untap", $0] : nil }
        case .tidy: return ["cleanup", "--prune=all"]
        case .install, .adopt, .update, .repair, .uninstall, .wipe, .keep, .release: break
        }
        guard let kind = packages.first?.kind, packages.allSatisfy({ $0.kind == kind && Package.isSafe($0.token) }), verb != .wipe || kind == .app else { return nil }
        let command = switch verb { case .update: "upgrade"; case .repair: "reinstall"; case .uninstall, .wipe: "uninstall"; case .keep: "pin"; case .release: "unpin"; default: "install" }
        let extra: [String] = switch verb { case .adopt: ["--adopt"]; case .wipe: ["--zap"]; default: [] }
        let force = command == "uninstall" && (kind == .tool || packages.contains(where: \.isBroken)) ? ["--force"] : []
        return [command, kind == .app ? "--cask" : "--formula"] + force + extra + ["--"] + packages.map(\.token)
    }
    /// Brings nothing new that would have to be scanned. And it's short, or can't be left halfway, so it can't be stopped once it runs.
    var isHousekeeping: Bool { switch verb { case .install, .adopt, .update, .repair, .uninstall, .wipe: false; case .keep, .release, .start, .stop, .connect, .disconnect, .tidy: true } }
    /// Homebrew doesn't care how a source is spelled, so `Some/Tap` and `some/tap` are the same.
    func isAboutTheSame(as other: Change) -> Bool {
        packages.contains { mine in other.packages.contains { $0.id == mine.id } } || (packages.isEmpty && other.packages.isEmpty && name?.lowercased() == other.name?.lowercased())
    }
}

public enum Step: Equatable, Sendable {
    /// Nothing on the Mac has changed yet, so it can still be stopped. The number is how much is done, from 0 to 1.
    case downloading(Double?)
    case changing
}

/// Makes sense of what Homebrew draws in a terminal.
struct Screen {
    private(set) var step = Step.downloading(nil), problem: String?, wantedPassword = false, isUnknownSource = false, keptFiles: [String] = []
    private var isListingKept = false
    private var rest = Data(), sizes: [Substring: (done: Double, all: Double)] = [:]
    init(step: Step = .downloading(nil)) { self.step = step }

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
        // the files macOS kept come right after that sentence, one on each line
        if isListingKept, line.hasPrefix("/") { keptFiles.append((String(line) as NSString).abbreviatingWithTildeInPath); return }
        isListingKept = line.contains("could not be trashed")
        if line.hasPrefix("==> ") {
            // only what surely comes before the first change. Anything else might already be one, and stopping halfway can lose an app
            if line.firstMatch(of: #/^==> (Trusted|Downloading|Fetching|Would|Auto-updat|Upgrading \d+ outdated)/#) == nil { step = .changing }
        } else if line.hasPrefix("Uninstalling ") { step = .changing   // for tools, it leaves the arrow out
        } else if line.hasPrefix("Error: ") { problem = String(line.dropFirst(7))   // the last one is written for people, the first can be a stack of commands
        } else if line.hasPrefix("sudo: "), line.contains("password") { wantedPassword = true
        // GitHub never says that something doesn't exist. It asks who wants to know
        } else if line.firstMatch(of: #/^fatal: (could not read Username|repository .* not found)/#) != nil { isUnknownSource = true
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

    /// Where a package keeps its files.
    func files(of package: Package) -> [URL] {
        if package.kind == .tool { return [prefix.appending(path: "Cellar/\(package.name)/\(package.installed ?? "")")] }
        // commands and installers have no app, and stay in Homebrew's own folder
        return [package.app, prefix.appending(path: "Caskroom/\(package.token.split(separator: "/").last ?? "")")].compactMap(\.self)
    }

    func installed() async throws -> [Package] {
        try Package.installed(from: try await read(["info", "--json=v2", "--installed"])).map { package in
            guard package.kind == .app, let folder = files(of: package).last, let receipt = try? Data(contentsOf: folder.appending(path: ".metadata/INSTALL_RECEIPT.json")) else { return package }
            var package = package; package.read(receipt: receipt); return package
        }
    }
    /// Fetches Homebrew's newest list of versions.
    func refresh() async throws { _ = try await read(["update"]) }
    func housekeeping() async -> Housekeeping {
        async let services = Service.list(from: read(["services", "info", "--all", "--json"])), sources = Source.list(from: read(["tap-info", "--json", "--installed"]))
        async let clutter = read(["cleanup", "--dry-run", "--prune=all"])
        return await Housekeeping(services: try? services, sources: try? sources, cleanUp: (try? clutter).map { CleanUp(from: String(decoding: $0, as: UTF8.self)) })
    }
    /// Homebrew writes what it finds where errors go, and then calls the whole thing a failure.
    func checkup() async throws -> [String] {
        let (text, status) = try await ask(["doctor"], isCheckup: true), found = Housekeeping.findings(in: String(decoding: text, as: UTF8.self))
        if found.isEmpty, status != 0 { throw Self.silence }
        return found
    }
    private static let silence = Failure(errorDescription: "Homebrew didn’t answer. Typing “brew doctor” in Terminal shows what’s wrong with it.")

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
        let (data, status) = try await ask(arguments)
        if status != 0 { throw Self.silence }
        return data
    }
    private func ask(_ arguments: [String], isCheckup: Bool = false) async throws -> (Data, Int32) {
        try await withCheckedThrowingContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async {
                answer.resume(with: Result {
                    let process = process(arguments), output = Pipe()
                    process.standardOutput = isCheckup ? FileHandle.nullDevice : output; process.standardError = isCheckup ? output : FileHandle.nullDevice
                    // it would complain about the short list of folders Crow starts it with, which has nothing to do with Terminal
                    if isCheckup { process.environment?["PATH"] = "\(prefix.path)/bin:\(prefix.path)/sbin:/usr/bin:/bin:/usr/sbin:/sbin" }
                    try process.run()
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    return (data, process.terminationStatus)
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
                    answer.resume(with: Result { try follow(process(arguments, for: change.what), of: change, heard: heard) { isStopped.withLock { $0 } } })
                }
            }
        } onCancel: { isStopped.withLock { $0 = true } }
    }

    /// Homebrew only shows how far it is when it thinks someone is looking at a terminal, so give it one.
    private func follow(_ process: Process, of change: Change, heard: (Step) -> Void, isStopped: () -> Bool) throws {
        var terminal: Int32 = -1, inside: Int32 = -1, size = winsize(ws_row: 50, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&terminal, &inside, nil, nil, &size) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(terminal) }
        let output = FileHandle(fileDescriptor: inside, closeOnDealloc: true)
        process.standardOutput = output; process.standardError = output
        do { defer { try? output.close() }; try process.run() }

        var screen = Screen(step: change.isHousekeeping ? .changing : .downloading(nil)), last: Step?, buffer = [UInt8](repeating: 0, count: 65_536), wasStopped = false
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
        if process.terminationStatus == 0 {
            if change.verb == .wipe, !screen.keptFiles.isEmpty { throw Failure(errorDescription: "The app is gone, but macOS kept some of its files. You can drag them to the Trash in Finder: \(screen.keptFiles.formatted(.list(type: .and)))") }
            return
        }
        if wasStopped { throw CancellationError() }
        // Homebrew deletes the app first
        if screen.wantedPassword { throw Failure(errorDescription: change.verb == .wipe ? "The app may be gone already, but some of its files need your password. Uninstall it again to delete them." : "It needs your password to go on, so it stopped.") }
        if screen.problem?.contains("App Management") == true { throw Failure(errorDescription: "macOS didn’t let Crow change that app. Turn on Crow under Full Disk Access in System Settings, then try again.") }
        if screen.problem?.contains("different from the one being installed") == true { throw Failure(errorDescription: "Homebrew has another version than you do. Move your copy to the Trash, then install it here.") }
        if screen.problem?.hasPrefix("Refusing to untap") == true { throw Failure(errorDescription: "Something from it is still on this Mac. Uninstall that first.") }
        if screen.isUnknownSource { throw Failure(errorDescription: "GitHub has no source with that name.") }
        let token = change.packages.count == 1 ? change.packages[0].token + ": " : "", problem = screen.problem.map { $0.hasPrefix(token) ? String($0.dropFirst(token.count)) : $0 }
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
    @ObservationIgnored var lastTry = Date.distantPast
    @ObservationIgnored private var lastLoad = Date.distantPast
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// The last look for new versions failed.
    public private(set) var isOutOfTouch = false
    /// Nothing until someone asks for it. From then on, every change brings it up to date before it leaves the queue.
    public private(set) var housekeeping: Housekeeping?
    /// What the last checkup found. Nothing if there wasn't one, empty if all is well.
    public private(set) var checkup: [String]?
    public private(set) var isChecking = false
    /// Apps that are on this Mac already and that Homebrew could keep up to date from now on.
    public private(set) var adoptable: [Package] = []
    private let find: @Sendable () -> Brew?, source: Catalogue
    public init(find: @escaping @Sendable () -> Brew?, catalogue: Catalogue = Catalogue()) { self.find = find; source = catalogue }

    public func reload(quietly: Bool = false) async {
        guard let brew = find() else { isMissing = true; installed = nil; return }
        isMissing = false
        do { installed = try await brew.installed() } catch { if !quietly { onProblem(error.localizedDescription) } }
        await findAdoptable()
    }
    private func findAdoptable() async {
        guard let installed, !catalogue.isEmpty else { return }
        adoptable = await Task.detached { [catalogue] in Package.adoptable(in: catalogue, beside: installed) }.value
    }
    /// Services, other sources and what could be cleaned up. Takes about a second.
    public func loadHousekeeping() async { housekeeping = await find()?.housekeeping() }
    /// Lets Homebrew look for anything wrong with itself, which can take a while.
    public func runCheckup() async {
        guard let brew = find(), !isChecking else { return }
        isChecking = true; defer { isChecking = false }
        do { checkup = try await brew.checkup() } catch { onProblem(error.localizedDescription) }
    }
    /// Shows what's here at once, then looks for new versions. At most once an hour, unless asked. If that fails, someone who looks at Homebrew can try again after ten minutes. Keeps problems to itself if nobody does.
    public func refresh(force: Bool = false, quietly: Bool = false) async {
        await reload(quietly: quietly)
        guard let brew = find(), queue.isEmpty, !isRefreshing, force || Date.now.timeIntervalSince(lastTry) > (isOutOfTouch && !quietly ? 600 : 3600) else { return }
        isRefreshing = true; lastTry = .now; defer { isRefreshing = false }
        do { try await brew.refresh(); isOutOfTouch = false } catch { isOutOfTouch = true; if force { onProblem(error.localizedDescription) } }
        await reload(quietly: quietly)   // also when it failed: one dead source is enough for that, and the rest may have arrived
    }
    /// Gets called for every letter someone types, and `Catalogue` itself keeps the list for a day. Whoever asks while it's still on its way waits for it too.
    public func loadCatalogue() async {
        if loading == nil {
            guard Date.now.timeIntervalSince(lastLoad) > 3600 else { return }
            loading = Task {
                do { catalogue = try await Task.detached { [source] in try await source.load() }.value; catalogueProblem = nil; lastLoad = .now; await findAdoptable() } catch { catalogueProblem = error.localizedDescription }
                loading = nil
            }
        }
        await loading?.value
    }

    public var updates: [Package] { installed?.filter(\.canUpdate) ?? [] }
    /// The catalogue, and what other sources have once `housekeeping` is loaded. Those come without a description.
    public var everything: [Package] { catalogue + (housekeeping?.sources ?? []).flatMap { $0.tools + $0.apps } }
    /// What's here from another source. Homebrew won't remove the source before these are gone.
    public func inUse(_ source: Source) -> [Package] { installed?.filter { $0.source?.lowercased() == source.id } ?? [] }
    /// Where a package keeps its files, to find out how big it is.
    public func files(of package: Package) -> [URL] { find()?.files(of: package) ?? [] }
    public func onThisMac(_ package: Package) -> Package? { installed?.first { $0.id == package.id } }
    public func isBusy(_ package: Package) -> Bool { isBusy(Change(.update, [package])) }
    /// Whether something about the same package, service or source is running or waiting.
    public func isBusy(_ change: Change) -> Bool { queue.contains { $0.isAboutTheSame(as: change) } }
    public var canStop: Bool { !queue.isEmpty && step != .changing }

    /// What can be updated without asking. Leaves out open apps, apps someone deleted, and anything from outside Homebrew, which people should look at one by one.
    public func ready(except open: Set<String>) -> [Package] { updates.filter { $0.source == nil && !isBusy($0) && ($0.kind == .tool || !$0.isOpen(open) && !$0.isBroken) } }
    /// shortcut: an app opened while its update waits in line still gets it. Homebrew asks it to quit first. Check again in `work` if that bothers anyone.
    public func updateAll(except open: Set<String>) {
        let ready = ready(except: open), tools = ready.filter { $0.kind == .tool }
        if !tools.isEmpty { add(Change(.update, tools)) }
        for app in ready where app.kind == .app { add(Change(.update, [app])) }
    }
    public func add(_ change: Change) {
        guard change.isValid, !isBusy(change) else { return }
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
            if change.isHousekeeping { step = .changing }
            do { try await run.value } catch is CancellationError {} catch { onProblem("\(change.what): \(error.localizedDescription)") }
            step = .changing   // too late to stop while Crow looks at the result
            async let here: Void = reload()
            if housekeeping != nil { await loadHousekeeping() }
            await here
            // also when it failed: part of it may have arrived. What was asked for always counts, because a new build can have the same version
            let new = (installed ?? []).filter { package in !change.isHousekeeping && change.packages.contains { $0.id == package.id } || before.map { $0[package.id] != package.installed } ?? false }
            if !new.isEmpty { onArrival(new.flatMap(brew.files)) }
            queue.removeFirst(); step = nil; current = nil
        }
    }
}
