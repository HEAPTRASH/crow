import CrowCore
import SwiftUI

/// Everything Homebrew put on this Mac, and everything it could.
struct HomebrewView: View {
    enum Page: String, CaseIterable { case here = "On this Mac", more = "Get more", chores = "Housekeeping" }
    @Environment(Brewery.self) private var brewery
    @State var page = Page.here
    @State var words = ""
    @State private var found: [Package] = []
    /// The app or tool someone wants to uninstall, and what it would leave behind.
    @State private var leaving: (package: Package, files: [URL], bytes: Int64?)?
    /// Crow is still looking for what this one would leave behind.
    @State private var counting: Package.ID?
    @State private var stranger: Change?
    @State private var showsAll = false
    @State private var open: Set<String> = []

    var body: some View {
        Group { if brewery.isMissing { missing.besideCrow().task(id: "missing") { await brewery.reload() } } else { list } }
            .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications)) { open = Set($0.compactMap { $0.bundleURL?.path }) }
            // someone may have installed Homebrew, or used it in Terminal
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { if page == .chores { await brewery.loadHousekeeping() }; await brewery.refresh() } }
    }

    @ViewBuilder private var missing: some View {
        title("Get apps the easy way"); words("Crow installs and updates apps with Homebrew, a free app store for the Mac. It isn’t on this Mac yet.")
        Button("Get Homebrew") { NSWorkspace.shared.open(Self.installer) }.buttonStyle(Pill(primary: true))
        words("Open the file it downloads, then come back here.")
    }
    /// Homebrew only makes its installer for Apple silicon.
    private static var installer: URL {
        #if arch(arm64)
        URL(string: "https://github.com/Homebrew/brew/releases/latest/download/Homebrew.pkg")!
        #else
        URL(string: "https://brew.sh")!
        #endif
    }

    private var list: some View {
        ListPage(title: "Apps", help: help) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    ForEach(Page.allCases, id: \.self) { item in
                        Button(item.rawValue) { page = item }.buttonStyle(.plain).font(.crow(15, .heavy)).fixedSize().padding(.horizontal, 14).frame(height: 40)
                            .background(page == item ? .white : .clear, in: .capsule).contentShape(.capsule).accessibilityAddTraits(page == item ? .isSelected : [])
                    }
                }
                .padding(4).background(.white.opacity(0.4), in: .capsule)
                if page != .chores {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet).accessibilityHidden(true)
                        Field(name: "Search", hint: "Search", text: $words)
                    }
                    .padding(.horizontal, 16).frame(width: 190, height: 48).background(.white, in: .capsule)
                }
            }
        } rows: {
            switch page { case .here: here; case .more: more; case .chores: HousekeepingRows { words = $0; page = .more } }
        }
        .safeAreaInset(edge: .bottom) { if let doing = brewery.doing { Busy(text: doing) } }
        .task { await brewery.refresh() }
        // the search needs to know what other sources have, and services can stop at any time
        .task(id: page) { if page == .chores || page == .more && brewery.housekeeping == nil { await brewery.loadHousekeeping() } }
        .task(id: "\(page) \(words) \(brewery.catalogue.count) \(brewery.housekeeping?.sources?.map(\.id) ?? [])") {
            guard page == .more else { return }
            await brewery.loadCatalogue()
            if !words.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }   // still typing
            let all = brewery.everything, words = words
            let best = await Task.detached { Package.search(words, in: all) }.value
            if !Task.isCancelled { found = best }
        }
        .confirmationDialog("Uninstall \(leaving?.package.name ?? "")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, presenting: leaving) { package, files, _ in
            Button("Uninstall", role: .destructive) { brewery.add(Change(.uninstall, [package])) }
            if !files.isEmpty { Button("Uninstall and delete its data", role: .destructive) { brewery.add(Change(.wipe, [package])) } }
        } message: { package, files, bytes in
            Text(package.kind == .app ? loss(of: package, files, bytes) : "Homebrew also removes helpers that nothing else needs.")
        }
        .confirmationDialog("Trust \(stranger?.packages.first?.source ?? "")?", isPresented: Binding { stranger != nil } set: { if !$0 { stranger = nil } }, presenting: stranger) { change in
            Button(change.verb == .update ? "Trust and update" : "Trust and install") { brewery.add(change) }
        } message: { Text("\($0.what) comes from \($0.packages.first?.source ?? ""), not from Homebrew itself. Nobody at Homebrew checks it.") }
    }
    /// Asks first if it's from someone outside Homebrew.
    private func add(_ change: Change) { if change.packages.contains(where: { $0.source != nil }) { stranger = change } else { brewery.add(change) } }
    private func leave(_ package: Package) {
        counting = package.id
        Task { let (files, bytes) = await package.remains(); if counting == package.id { leaving = (package, files, bytes); counting = nil } }
    }
    private func loss(of package: Package, _ files: [URL], _ bytes: Int64?) -> String {
        let app = "Homebrew deletes the app for good. What it saved on this Mac stays.\(package.asksPassword ? " It will ask for your Mac password." : "")"
        if files.isEmpty { return app }
        return app + "\n\nYou can delete its data too, which can include messages, mail or accounts. \(files.count == 1 ? "It’s 1 item" : "It’s \(files.count.formatted()) items")\(bytes.map { ", " + size($0) } ?? ""): \(few(files.map(\.lastPathComponent), 30))."
            + "\n\nHomebrew puts what it can in the Trash, but you may not get everything back. Other apps by the same maker may use some of it.\(package.wipeAsksPassword && !package.asksPassword ? " It may ask for your Mac password." : "")"
    }
    private var help: String {
        if page == .more { return "Crow scans whatever arrives." }
        if page == .chores { return "Keep Homebrew itself in good shape." }
        guard brewery.installed != nil else { return "Asking Homebrew what’s here." }
        return switch brewery.updates.count { case 0: brewery.isOutOfTouch ? "Couldn’t check for updates." : "No updates right now."; case 1: "1 update is ready."; case let n: "\(n) updates are ready." }
    }

    // MARK: On this Mac

    @ViewBuilder private var here: some View {
        if let all = brewery.installed {
            let shown = all.filter { ($0.wasAskedFor || $0.canUpdate) && matches($0) }.sorted { ($0.canUpdate ? 0 : 1, $0.kind == .app ? 0 : 1, $0.name.lowercased()) < ($1.canUpdate ? 0 : 1, $1.kind == .app ? 0 : 1, $1.name.lowercased()) }
            if words.isEmpty, brewery.updates.count > 1 {
                let isReady = !brewery.ready(except: open).isEmpty
                HStack {
                    Text(brewery.leftOut).font(.crow(15)).foregroundStyle(Color.quiet)
                    Spacer()
                    Button("Update everything") { brewery.updateAll(except: open) }.buttonStyle(TextButton()).disabled(!isReady).opacity(isReady ? 1 : 0.35)
                }
                .padding(.leading, 22).padding(.trailing, 10).padding(.vertical, 4).overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 2) }
            }
            ForEach(shown) { package in
                let isOpen = package.isOpen(open), isBroken = package.isBroken, needy = all.first { $0.needs.contains(package.token) }
                Row(icon: package.app, symbol: package.symbol, name: package.name, detail: package.summary, note: isBroken ? "The app is missing" : note(package, isOpen: isOpen, needy: needy), noteColor: .quiet) {
                    InfoButton(package: package)
                    if brewery.isBusy(package) { ProgressView().controlSize(.small).padding(.trailing, 12) } else {
                        // the same room for each, so the buttons line up
                        ZStack {
                            if isBroken {
                                Button("Repair") { add(Change(.repair, [package])) }.buttonStyle(TextButton()).help("Install it again").accessibilityLabel("Install \(package.name) again")
                            } else if package.canUpdate {
                                Button("Update") { add(Change(.update, [package])) }.buttonStyle(TextButton()).disabled(isOpen).opacity(isOpen ? 0.35 : 1).accessibilityLabel("Update \(package.name)")
                            } else if let app = package.app {
                                Button("Open") { NSWorkspace.shared.open(app) }.buttonStyle(TextButton()).accessibilityLabel("Open \(package.name)")
                            }
                        }.frame(width: 88, alignment: .trailing)
                        let isCounting = counting == package.id
                        Button("Uninstall") { leave(package) }.buttonStyle(TextButton(color: .danger)).disabled(isOpen || needy != nil || isCounting).opacity(isCounting ? 0 : isOpen || needy != nil ? 0.35 : 1).accessibilityLabel("Uninstall \(package.name)")
                            .overlay { if isCounting { ProgressView().controlSize(.small) } }
                    }
                }
            }
            if shown.isEmpty { empty(words.isEmpty ? "Homebrew hasn’t installed anything yet." : "Nothing here is called that.", "Get more") { page = .more } }
            else if words.isEmpty, case let helpers = all.count - shown.count, helpers > 0 { Text("Plus \(helpers.formatted()) helpers that these need.").font(.crow(15)).foregroundStyle(Color.quiet).padding(16) }
        } else { ProgressView().controlSize(.small).padding(24).frame(maxWidth: .infinity) }
    }
    private func matches(_ package: Package) -> Bool { words.isEmpty || [package.name, package.token, package.about].contains { $0.localizedStandardContains(words) } }
    private func note(_ package: Package, isOpen: Bool, needy: Package?) -> String {
        if isOpen { return "It’s open. Quit it first" }
        if package.canUpdate { return "\(package.installed ?? "") → \(package.version)" }
        if package.isPinned { return "Kept at \(package.installed ?? "")" }
        return needy.map { "\($0.name) needs it" } ?? (package.isRetired ? "No more updates" : package.installed ?? "")
    }

    // MARK: Get more

    @ViewBuilder private var more: some View {
        if brewery.catalogue.isEmpty {
            if let problem = brewery.catalogueProblem { empty(problem, "Try again") { Task { await brewery.loadCatalogue() } } } else { ProgressView().controlSize(.small).padding(24).frame(maxWidth: .infinity) }
        } else {
            let mine = words.isEmpty ? brewery.adoptable : []
            if !mine.isEmpty {
                Heading(name: "Already on this Mac", detail: "Homebrew can keep these up to date from now on.") {
                    if mine.count > 4 { Button(showsAll ? "Show fewer" : "Show all \(mine.count)") { showsAll.toggle() }.buttonStyle(TextButton()) }
                }
                ForEach(showsAll ? mine : Array(mine.prefix(4))) { offer($0, note: "Homebrew has \($0.version)") }
                Heading(name: "Popular", detail: "What people install most.") {}
            }
            ForEach(found.filter { !mine.contains($0) }) { offer($0) }
            if found.isEmpty, !words.isEmpty { Text("Homebrew doesn’t have that.").foregroundStyle(Color.quiet).padding(24).frame(maxWidth: .infinity) }
        }
    }
    private func offer(_ package: Package, note: String? = nil) -> some View {
        let mine = brewery.onThisMac(package), there = package.app.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, isDoubtful = mine == nil && package.isDoubtful
        return Row(icon: there ? package.app : nil, symbol: package.symbol, name: package.name, detail: package.summary, note: note ?? (isDoubtful ? "Yours may be another app" : mine == nil && there ? "You already have it" : package.asksPassword && mine == nil ? "Asks for your password" : package.version), noteColor: .quiet) {
            InfoButton(package: package)
            if brewery.isBusy(package) { ProgressView().controlSize(.small).frame(width: 96) }
            else if mine != nil { Text("Installed").font(.crow(15, .heavy)).foregroundStyle(Color.quiet).frame(width: 96) }
            else if isDoubtful { Button("Install") {}.buttonStyle(TextButton()).frame(width: 96).disabled(true).opacity(0.35).help("An app with this name is here already, and Crow can’t tell if it’s the same one").accessibilityLabel("Install \(package.name)") }
            else if there { Button("Take over") { add(Change(.adopt, [package])) }.buttonStyle(TextButton()).frame(width: 96).help("Let Homebrew update it from now on").accessibilityLabel("Let Homebrew update \(package.name) from now on") }
            else { Button("Install") { add(Change(.install, [package])) }.buttonStyle(TextButton()).frame(width: 96).accessibilityLabel("Install \(package.name)") }
        }
    }
    private func empty(_ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) { Text(text).foregroundStyle(Color.quiet); Button(button, action: action).buttonStyle(TextButton()) }.padding(20).frame(maxWidth: .infinity)
    }
}

private extension Package {
    var symbol: String { kind == .tool ? "terminal.fill" : "shippingbox.fill" }
    /// Homebrew only describes what it has itself.
    var summary: String { about.isEmpty ? source.map { "From \($0)" } ?? "" : about }
}

extension Brewery {
    /// What "Update everything" doesn't update, for people.
    var leftOut: String { updates.contains { $0.source != nil } ? "Open apps and things from other sources are left out." : "Apps that are open are left out." }
    /// What it's busy with, for people.
    var doing: String? {
        guard let change = queue.first else { return nil }
        let what = change.packages.count > 1 ? "\(change.packages.count) tools" : change.what
        if case .downloading(let part) = step, change.verb != .uninstall, change.verb != .wipe { return "Downloading \(what)\(part.map { ", " + $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")" }
        return switch change.verb { case .install: "Installing \(what)"; case .adopt: "Taking over \(what)"; case .update: "Updating \(what)"; case .repair: "Repairing \(what)"; case .uninstall, .wipe: "Uninstalling \(what)"
        case .keep: "Keeping \(what) as it is"; case .release: "Allowing updates for \(what)"; case .start: "Starting \(what)"; case .stop: "Stopping \(what)"
        case .connect: "Adding \(what)"; case .disconnect: "Removing \(what)"; case .tidy: "Cleaning up" }
    }
}

/// What Homebrew is doing, at the bottom of the page.
private struct Busy: View {
    @Environment(Brewery.self) private var brewery
    let text: String
    var body: some View {
        let next = brewery.queue.dropFirst()
        HStack(spacing: 14) {
            if case .downloading(let part?) = brewery.step { ProgressView(value: part).frame(width: 90).tint(.ink) } else { ProgressView().controlSize(.small) }
            Text(text).font(.crow(16, .heavy)).lineLimit(1).truncationMode(.middle)
            Spacer()
            if !next.isEmpty { Button("\(next.count) waiting. Cancel \(next.count == 1 ? "it" : "them")") { next.forEach(brewery.drop) }.buttonStyle(TextButton(color: .quiet)) }
            // halfway through a change, stopping could lose the app
            Button("Stop") { brewery.stop() }.buttonStyle(TextButton(color: .danger)).disabled(!brewery.canStop).opacity(brewery.canStop ? 1 : 0.35)
        }
        .padding(.leading, 24).padding(.trailing, 12).frame(height: 56).background(.white, in: .capsule).shadow(color: .ink.opacity(0.12), radius: 12, y: 4)
        .padding(.horizontal, 40).padding(.bottom, 20)
    }
}

/// The window that asks for the Mac password. `sudo` starts a second Crow for it and reads the answer directly, so the Crow that's running never sees it.
enum PasswordWindow {
    static func ask(for what: String) -> Never {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let question = NSAlert(), field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        question.messageText = "Homebrew needs your Mac password"
        question.informativeText = "macOS asks for it to change \(what). Crow hands it straight to macOS and doesn’t keep it."
        field.setAccessibilityLabel("Mac password"); question.accessoryView = field
        question.addButton(withTitle: "Continue"); question.addButton(withTitle: "Cancel")
        question.window.initialFirstResponder = field; question.window.level = .floating
        app.activate()
        guard question.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { exit(1) }
        print(field.stringValue); exit(0)
    }
}
