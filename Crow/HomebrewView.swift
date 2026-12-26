import CrowCore
import SwiftUI

/// Everything Homebrew put on this Mac, and everything it could.
struct HomebrewView: View {
    enum Page: String, CaseIterable { case here = "On this Mac", more = "Get more" }
    @Environment(Brewery.self) private var brewery
    @State var page = Page.here
    @State var words = ""
    @State private var found: [Package] = []
    @State private var leaving: Package?
    @State private var stranger: Package?
    @State private var open: Set<String> = []

    var body: some View {
        Group { if brewery.isMissing { missing.besideCrow().task(id: "missing") { await brewery.reload() } } else { list } }
            .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications)) { open = Set($0.compactMap { $0.bundleURL?.path }) }
            // someone may have installed Homebrew, or used it in Terminal
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await brewery.refresh() } }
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
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet).accessibilityHidden(true)
                    TextField("Search", text: $words, prompt: Text("Search").foregroundStyle(Color.quiet)).textFieldStyle(.plain)
                }
                .padding(.horizontal, 16).frame(width: 190, height: 48).background(.white, in: .capsule)
            }
        } rows: {
            if page == .here { here } else { more }
        }
        .safeAreaInset(edge: .bottom) { if let change = brewery.queue.first { Busy(change: change) } }
        .task { await brewery.refresh() }
        .task(id: "\(page) \(words) \(brewery.catalogue.count)") {
            guard page == .more else { return }
            await brewery.loadCatalogue()
            if !words.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }   // still typing
            let all = brewery.catalogue, words = words
            let best = await Task.detached { Package.search(words, in: all) }.value
            if !Task.isCancelled { found = best }
        }
        .confirmationDialog("Uninstall \(leaving?.name ?? "")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, presenting: leaving) { package in
            Button("Uninstall", role: .destructive) { brewery.add(Change(.uninstall, [package])) }
        } message: { package in
            Text(package.kind == .app ? "Homebrew deletes the app for good. Its settings and your documents stay.\(package.asksPassword ? " It will ask for your Mac password." : "")" : "Homebrew also removes helpers that nothing else needs.")
        }
        .confirmationDialog("Trust \(stranger?.source ?? "")?", isPresented: Binding { stranger != nil } set: { if !$0 { stranger = nil } }, presenting: stranger) { package in
            Button("Trust and update") { brewery.add(Change(.update, [package])) }
        } message: { Text("\($0.name) comes from \($0.source ?? ""), not from Homebrew itself. Nobody at Homebrew checks it.") }
    }
    private var help: String {
        guard page == .here else { return "Everything comes from Homebrew. Crow scans whatever arrives." }
        guard brewery.installed != nil else { return "Asking Homebrew what’s here." }
        return switch brewery.updates.count { case 0: brewery.isOutOfTouch ? "Crow couldn’t look for new versions." : "Everything from Homebrew is up to date."; case 1: "1 update is ready."; case let n: "\(n) updates are ready." }
    }

    // MARK: On this Mac

    @ViewBuilder private var here: some View {
        if let all = brewery.installed {
            let shown = all.filter { ($0.wasAskedFor || $0.canUpdate) && matches($0) }.sorted { ($0.canUpdate ? 0 : 1, $0.kind == .app ? 0 : 1, $0.name.lowercased()) < ($1.canUpdate ? 0 : 1, $1.kind == .app ? 0 : 1, $1.name.lowercased()) }
            if words.isEmpty, brewery.updates.count > 1 {
                HStack {
                    Text("Apps that are open are left out.").font(.crow(15)).foregroundStyle(Color.quiet)
                    Spacer()
                    Button("Update everything") { brewery.updateAll(except: open) }.buttonStyle(TextButton())
                }
                .padding(.leading, 22).padding(.trailing, 10).padding(.vertical, 4).overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 2) }
            }
            ForEach(shown) { package in
                let isOpen = package.isOpen(open), isBroken = package.isBroken, needy = all.first { $0.needs.contains(package.token) }
                Row(icon: package.app, symbol: package.symbol, name: package.name, detail: package.about, note: isBroken ? "The app is missing" : note(package, isOpen: isOpen, needy: needy), noteColor: .quiet) {
                    if brewery.isBusy(package) { ProgressView().controlSize(.small).padding(.trailing, 12) } else {
                        if isBroken {
                            Button("Repair") { brewery.add(Change(.repair, [package])) }.buttonStyle(TextButton()).help("Install it again").accessibilityLabel("Install \(package.name) again")
                        } else if package.canUpdate {
                            Button("Update") { if package.source == nil { brewery.add(Change(.update, [package])) } else { stranger = package } }.buttonStyle(TextButton()).disabled(isOpen).opacity(isOpen ? 0.35 : 1).accessibilityLabel("Update \(package.name)")
                        } else if let app = package.app {
                            Button("Open") { NSWorkspace.shared.open(app) }.buttonStyle(TextButton()).accessibilityLabel("Open \(package.name)")
                        }
                        Button("Uninstall") { leaving = package }.buttonStyle(TextButton(color: .danger)).disabled(isOpen || needy != nil).opacity(isOpen || needy != nil ? 0.35 : 1).accessibilityLabel("Uninstall \(package.name)")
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
        return needy.map { "\($0.name) needs it" } ?? package.installed ?? ""
    }

    // MARK: Get more

    @ViewBuilder private var more: some View {
        if brewery.catalogue.isEmpty {
            if let problem = brewery.catalogueProblem { empty(problem, "Try again") { Task { await brewery.loadCatalogue() } } } else { ProgressView().controlSize(.small).padding(24).frame(maxWidth: .infinity) }
        } else {
            ForEach(found) { package in
                let mine = brewery.onThisMac(package), there = package.app.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                Row(icon: there ? package.app : nil, symbol: package.symbol, name: package.name, detail: package.about, note: mine == nil && there ? "You already have it" : package.asksPassword && mine == nil ? "Asks for your password" : package.version, noteColor: .quiet) {
                    if let page = package.homepage { Button("Website") { NSWorkspace.shared.open(page) }.buttonStyle(TextButton(color: .quiet)).accessibilityLabel("Website of \(package.name)") }
                    if brewery.isBusy(package) { ProgressView().controlSize(.small).frame(width: 96) }
                    else if mine != nil { Text("Installed").font(.crow(15, .heavy)).foregroundStyle(Color.quiet).frame(width: 96) }
                    else if there { Button("Take over") { brewery.add(Change(.adopt, [package])) }.buttonStyle(TextButton()).frame(width: 96).help("Let Homebrew update it from now on").accessibilityLabel("Let Homebrew update \(package.name) from now on") }
                    else { Button("Install") { brewery.add(Change(.install, [package])) }.buttonStyle(TextButton()).frame(width: 96).accessibilityLabel("Install \(package.name)") }
                }
            }
            if found.isEmpty, !words.isEmpty { Text("Homebrew doesn’t have that.").foregroundStyle(Color.quiet).padding(24).frame(maxWidth: .infinity) }
        }
    }
    private func empty(_ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) { Text(text).foregroundStyle(Color.quiet); Button(button, action: action).buttonStyle(TextButton()) }.padding(20).frame(maxWidth: .infinity)
    }
}

private extension Package { var symbol: String { kind == .tool ? "terminal.fill" : "shippingbox.fill" } }

/// What Homebrew is doing, at the bottom of the page.
private struct Busy: View {
    @Environment(Brewery.self) private var brewery
    let change: Change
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
    private var text: String {
        let what = change.packages.count == 1 ? change.packages[0].name : "\(change.packages.count) tools"
        if case .downloading(let part) = brewery.step, change.verb != .uninstall { return "Downloading \(what)\(part.map { ", " + $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")" }
        return switch change.verb { case .install: "Installing \(what)"; case .adopt: "Taking over \(what)"; case .update: "Updating \(what)"; case .repair: "Repairing \(what)"; case .uninstall: "Uninstalling \(what)" }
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
