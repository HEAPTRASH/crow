import Foundation
import Observation

/// Everything the app knows. The windows only draw this.
@MainActor @Observable public final class Crow {
    public enum Face: Sendable { case asleep, watching, scanning, caught }
    public struct Scan: Codable, Sendable {
        public let date: Date, checked: Int, unreadable: Int
        /// Missing in scans saved by older versions.
        public var found: Int?
    }

    public private(set) var caught: [Threat] = []
    public private(set) var captives: [Captive]
    public private(set) var startup: [StartupItem] = []
    public private(set) var lastScan: Scan?
    /// The last time the user checked just a file or folder.
    public private(set) var lastCheck: Scan?
    /// The one file or app behind `lastCheck`, if it was only one.
    public private(set) var checkedFile: URL?
    public private(set) var progress: MalwareScanner.Progress?
    public private(set) var napUntil: Date?
    public private(set) var job: Task<Void, Never>?
    /// What went wrong, until someone has seen it. Homebrew can have several in a row.
    public var problems: [String] = []
    public func complain(_ problem: String) { if !problems.contains(problem) { problems.append(problem) } }
    @ObservationIgnored public var onCatch: ([Threat]) -> Void = { _ in }
    @ObservationIgnored public var onAct: (Act) -> Void = { _ in }
    /// Programs that are paused because of what they do, not which file they are.
    public private(set) var acts: [Act] = [] { didSet { saveHeld() } }

    private var scanner: MalwareScanner?
    private var behaviour: MalwareScanner?
    private let quarantine: Quarantine, defaults: UserDefaults
    /// Programs stopped in their tracks until the user decides.
    private var paused: [URL: Set<Processes.Running>] = [:] { didSet { saveHeld() } }
    /// Saved, so a paused program can still be dealt with if Crow quits or crashes in between.
    private struct Held: Codable { let acts: [Act], threats: [Threat], paused: [URL: Set<Processes.Running>] }
    private func saveHeld() { defaults.set(try? JSONEncoder().encode(Held(acts: acts, threats: caught.filter(isPaused), paused: paused)), forKey: "held") }
    /// What the running scan caught since the user was last told.
    @ObservationIgnored private var untold: [Threat]?
    @ObservationIgnored private var seen: Set<Processes.Running> = []
    /// Programs the user allowed even though they look wrong.
    @ObservationIgnored private var excused: Set<Processes.Running> = []
    @ObservationIgnored private var cleared: [URL: Date] = [:]
    /// Fingerprints the bug list says were flagged by mistake.
    @ObservationIgnored private var fine: Set<String>
    private var allowed: Set<String> { kept.union(fine) }
    private var kept: Set<String> { didSet { defaults.set(Array(kept), forKey: "kept") } }

    public init(scanner: MalwareScanner?, behaviour: MalwareScanner? = nil, fine: Set<String> = [], quarantine: Quarantine, defaults: UserDefaults) {
        self.scanner = scanner; self.behaviour = behaviour; self.fine = fine; self.quarantine = quarantine; self.defaults = defaults
        kept = Set(defaults.stringArray(forKey: "kept") ?? [])
        lastScan = defaults.data(forKey: "lastScan").flatMap { try? JSONDecoder().decode(Scan.self, from: $0) }
        quarantine.purge()
        captives = quarantine.captives()
        if let held = defaults.data(forKey: "held").flatMap({ try? JSONDecoder().decode(Held.self, from: $0) }) {
            let running = Processes.list()
            caught = held.threats.filter { !(held.paused[$0.file] ?? []).isDisjoint(with: running) }
            paused = held.paused.filter { !$0.value.isDisjoint(with: running) }
            acts = held.acts.filter { !$0.programs.isDisjoint(with: running) }
        }
    }

    public var face: Face {
        if scanner == nil { return .asleep }
        if progress != nil { return .scanning }
        return caught.isEmpty && acts.isEmpty ? .watching : .caught
    }
    /// Without permission or during a nap Crow sleeps, but never on top of something it caught: that would hide a paused program.
    public func face(allowed: Bool) -> Face { face == .watching && !(allowed && !isNapping) ? .asleep : face }
    public var isNapping: Bool { napUntil.map { $0 > .now } ?? false }
    /// How far along a full scan is, going by how many files the last one had.
    public var fraction: Double? {
        guard let progress, let total = lastScan?.checked, total > 0 else { return nil }
        return min(0.99, Double(progress.checked) / Double(total))
    }

    // MARK: Scanning

    public func scan(_ roots: [URL], full: Bool) {
        guard let scanner, job == nil else { return }
        progress = .init()
        job = Task(priority: .utility) {
            let report = await scanner.sweep(roots, skipping: [quarantine.folder], allowed: allowed) { [weak self] in await self?.show($0) }
            if let untold, !untold.isEmpty { onCatch(untold) }
            untold = nil
            if report.finished {
                let scan = Scan(date: .now, checked: report.checked, unreadable: report.unreadable, found: report.threats.count)
                if full { lastScan = scan; defaults.set(try? JSONEncoder().encode(scan), forKey: "lastScan") } else { lastCheck = scan; checkedFile = roots.count == 1 ? roots[0] : nil }
            }
            progress = nil; job = nil
        }
    }
    public func stop() { job?.cancel() }
    private func show(_ update: MalwareScanner.Progress) { progress = update; add(update.found, fromScan: true) }

    /// Files that just landed in a watched folder.
    public func arrived(_ files: [URL]) async {
        guard !isNapping else { return }
        waiting.formUnion(files)
        if isChecking { return }   // whoever is checking takes these next
        isChecking = true; defer { isChecking = false }
        // copying a big folder reports every file and folder in it, so check what has piled up in one go
        while let scanner, !waiting.isEmpty {
            let next = Self.topmost(waiting); waiting = []
            add(await scanner.sweep(next, skipping: [quarantine.folder], allowed: allowed) { _ in }.threats)
        }
    }
    @ObservationIgnored private var waiting: Set<URL> = []
    @ObservationIgnored private var isChecking = false
    /// Leaves out whatever is inside another folder on the list.
    nonisolated static func topmost(_ files: Set<URL>) -> [URL] {
        let paths = Set(files.map(\.path))
        return files.filter { file in !sequence(first: file.path, next: { $0 == "/" || $0.isEmpty ? nil : ($0 as NSString).deletingLastPathComponent }).dropFirst().contains(where: paths.contains) }
    }
    /// Swaps in a newer bug list.
    public func load(_ scanner: MalwareScanner, behaviour: MalwareScanner? = nil, fine: Set<String> = []) {
        self.scanner = scanner; self.behaviour = behaviour; self.fine = fine; seen = []; cleared = [:]
        for threat in caught where isKept(threat) { settle(threat, SIGCONT) }
    }
    public var ruleCount: Int { scanner?.ruleCount ?? 0 }

    /// Checks whatever started since the last look. The first look covers everything.
    public func checkRunning(_ running: Set<Processes.Running> = Processes.list()) async {
        hold()
        guard let scanner, !isNapping else { return }
        let new = running.subtracting(seen); seen = running
        if new.isEmpty { return }
        let known = cleared, allowed = allowed, behaviour = behaviour
        // first, because a script can do its damage faster than a file can be checked
        let acts = await Task.detached(priority: .userInitiated) { behaviour.map { Act.find(in: new, using: $0) } ?? [] }.value
        excused.formIntersection(running)
        if !acts.isEmpty { for program in excused { excused.formUnion(Processes.family(of: program)) } }
        for act in acts {
            // whatever an allowed script starts is allowed too
            if allowed.contains(act.memory) || !excused.isDisjoint(with: act.programs) { excused.formUnion(act.programs) } else { pause(act) }
        }
        let (threats, clean) = await Task.detached(priority: .utility) {
            let files = Set(new.flatMap(Processes.files)).filter { known[$0] == nil || known[$0] != $0.lastChange }
            let dates = files.reduce(into: [:]) { $0[$1] = $1.lastChange }
            let report = await scanner.sweep(Array(files), skipping: [], allowed: allowed) { _ in }
            let bad = Set(report.threats.flatMap(\.matches))
            return (report.threats, dates.filter { !bad.contains($0.key.canonical) })
        }.value
        if scanner === self.scanner { cleared.merge(clean) { $1 } }   // newer rules may see it differently
        add(threats)
    }
    /// Closing a Terminal window wakes whatever was paused in it, so pause it again. Forgets programs that have ended.
    private func hold() {
        guard isHolding else { return }
        let still = acts.map { act in var act = act; act.programs = Processes.send(SIGSTOP, to: act.programs.union(act.programs.flatMap(Processes.family))); return act }.filter { !$0.programs.isEmpty }
        if still.map(\.programs) != acts.map(\.programs) { acts = still }
        let files = paused.mapValues { Processes.send(SIGSTOP, to: $0) }.filter { !$0.value.isEmpty }
        if files != paused { paused = files }
    }
    public var isHolding: Bool { !acts.isEmpty || paused.contains { !$0.value.isEmpty } }
    /// Nothing stays frozen once Crow is gone.
    public func letGo() { acts.forEach { finish($0, SIGCONT) }; paused.values.forEach { Processes.send(SIGCONT, to: $0) }; paused = [:] }
    private func pause(_ act: Act) {
        // the parts of one pipeline can each look wrong, but it's still one thing
        guard !acts.contains(where: { !$0.programs.isDisjoint(with: act.programs) }) else { return }
        let programs = Processes.send(SIGSTOP, to: act.programs)
        if programs.isEmpty { return }   // already over
        var act = act; act.programs = programs; acts.append(act); onAct(act)
    }
    /// The user says it's fine.
    public func allow(_ act: Act) {
        if act.isRecognisable { kept.insert(act.memory) }
        excused.formUnion(act.programs)
        finish(act, SIGCONT)
    }
    private func finish(_ act: Act, _ signal: Int32) { Processes.send(signal, to: act.programs); acts.removeAll { $0.id == act.id } }

    public func isPaused(_ threat: Threat) -> Bool { !(paused[threat.file] ?? []).isEmpty }
    public func nap(until date: Date?) { napUntil = date }

    private func add(_ threats: [Threat], fromScan: Bool = false) {
        // it may have been locked up or kept while the check was still going on
        let threats = threats.filter { FileManager.default.fileExists(atPath: $0.file.path) && !isKept($0) }
        if threats.isEmpty { return }
        let running = Processes.running(threats.map(\.file)); var news: [Threat] = []
        for threat in threats {
            let isNew = caught.merge(threat), before = paused[threat.file] ?? [], stopped = Processes.send(SIGSTOP, to: running[threat.file] ?? [])
            let justOpened = !stopped.isSubset(of: before)
            if justOpened { paused[threat.file] = before.union(stopped) }
            if isNew || justOpened { news.append(threat) }
        }
        if news.isEmpty { return }
        // one alert when a scan finds the first bug and one at the end, not hundreds, unless something is frozen now
        if fromScan, untold != nil, !news.contains(where: isPaused) { untold! += news } else { if fromScan, untold == nil { untold = [] }; onCatch(news) }
    }
    private func isKept(_ threat: Threat) -> Bool { let allowed = allowed; return !allowed.isEmpty && threat.matches.allSatisfy { (try? MalwareScanner.fingerprint($0)).map(allowed.contains) ?? false } }

    // MARK: Dealing with bugs

    /// Drops anything the user has since deleted or moved.
    public func forgetMissing() {
        for threat in caught {
            var info = stat()
            if lstat(threat.file.path, &info) != 0, errno == ENOENT { settle(threat, SIGKILL) }
        }
    }
    /// The user has decided: let its programs go on, or end them for good.
    private func settle(_ threat: Threat, _ signal: Int32) {
        Processes.send(signal, to: paused.removeValue(forKey: threat.file) ?? [])
        caught.removeAll { $0.id == threat.id }
    }
    public func quarantineAll() {
        forgetMissing()
        acts.forEach { finish($0, SIGKILL) }
        for threat in caught {
            attempt("lock up", threat) {
                let running = Processes.running(threat.file); paused[threat.file, default: []].formUnion(running)
                try quarantine.lock(threat, stopping: running.map(\.pid)); settle(threat, SIGKILL)
            }
        }
    }
    public func keep(_ threat: Threat) {
        attempt("keep", threat) { try remember(threat); settle(threat, SIGCONT) }
    }
    public func release(_ c: Captive) {
        attempt("restore", c.threat) { try quarantine.release(c); try remember(c.threat) }
    }
    public func delete(_ c: Captive) {
        attempt("delete", c.threat) { try quarantine.delete(c) }
    }
    private func remember(_ threat: Threat) throws { try kept.formUnion(threat.matches.filter { FileManager.default.fileExists(atPath: $0.path) }.map(MalwareScanner.fingerprint)) }

    private func attempt(_ verb: String, _ threat: Threat, _ work: () throws -> Void) {
        do { try work() } catch CocoaError.userCancelled { } catch { complain("Crow couldn’t \(verb) \(threat.file.lastPathComponent). \(error.localizedDescription)") }
        captives = quarantine.captives()
    }

    // MARK: Startup items

    /// Rereads what starts with the Mac and returns anything that wasn't there before.
    /// Without permission macOS hides some of them, so that list isn't worth comparing with.
    @discardableResult public func refreshStartup(_ items: [StartupItem] = StartupItem.all(), sawEverything: Bool = true) -> [StartupItem] {
        startup = items
        guard sawEverything else { return [] }
        let known = defaults.stringArray(forKey: "startupItems")
        defaults.set(startup.map(\.id), forKey: "startupItems")
        guard let known else { return [] }   // first run: nothing to compare with
        return startup.filter { !known.contains($0.id) }
    }

    // MARK: Who's listening

    public private(set) var snoops: [Snoop] = []
    /// Returns apps that started listening for the first time, and the camera every time it turns on.
    @discardableResult public func refreshSnoops(_ now: [Snoop] = Snoop.current()) -> [Snoop] {
        let before = snoops, known = defaults.stringArray(forKey: "snoops")
        if now != before { snoops = now }
        let all = Set(known ?? []).union(now.map(\.id))
        if known == nil || all.count != known?.count { defaults.set(Array(all), forKey: "snoops") }
        guard let known else { return [] }   // first run: nothing to compare with
        return now.filter { $0.sense == .camera ? !before.contains($0) : !known.contains($0.id) }
    }
}
