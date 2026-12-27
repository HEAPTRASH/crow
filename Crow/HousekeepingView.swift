import CrowCore
import SwiftUI

/// Everything about Homebrew that isn't one app or tool: what it could throw out, whether it's well, what runs in the background and where else things come from.
struct HousekeepingRows: View {
    @Environment(Brewery.self) private var brewery
    @Environment(Crow.self) private var crow
    /// Shows what a source has, in Get more.
    let show: (String) -> Void
    @State private var sure = false
    @State private var picking = false
    @State private var isReading = false
    @State private var restoring: AppList?
    @State private var removing: Source?
    @State private var newcomer = ""

    var body: some View {
        if let state = brewery.housekeeping {
            // not lazy, so nothing someone just typed or opened goes away by scrolling
            VStack(spacing: 0) { cleanUp(state.cleanUp); checkup; list; services(state.services); sources(state.sources) }
        } else { ProgressView().controlSize(.small).padding(24).frame(maxWidth: .infinity) }
    }
    private func line(_ text: String) -> some View {
        Text(text).font(.crow(15)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 2) }
    }
    private var spinner: some View { ProgressView().controlSize(.small).padding(.trailing, 12) }
    private static let silence = "Homebrew didn’t answer. The checkup may know why."

    // MARK: One of each

    private func cleanUp(_ clutter: CleanUp?) -> some View {
        // Homebrew writes 82MB
        let bytes = clutter?.size?.replacing(#/[KMGT]?B$/#) { " " + $0.output } ?? "", helpers = clutter?.helpers ?? []
        return Row(symbol: "trash.fill", width: 216, name: "Clean-up", detail: clutter.map { $0.isEmpty ? "There’s nothing to throw out" : helpers.isEmpty ? "Old versions and downloads" : "Old versions, downloads and helpers" } ?? Self.silence, note: bytes, noteColor: .ink) {
            if brewery.isBusy(Change(.tidy)) { spinner } else if clutter?.isEmpty == false {
                Button("Clean up") { sure = true }.buttonStyle(TextButton())
                    .confirmationDialog(bytes.isEmpty ? "Clean up?" : "Clean up \(bytes)?", isPresented: $sure) { Button("Clean up", role: .destructive) { brewery.add(Change(.tidy)) } } message: {
                        Text("Homebrew deletes old versions and everything it downloaded to install things.\(helpers.isEmpty ? "" : " It also uninstalls \(helpers.count == 1 ? "a helper" : "\(helpers.count) helpers") that nothing needs any more: \(helpers.formatted(.list(type: .and))).") You can’t undo this.")
                    }
            }
        }
    }

    @ViewBuilder private var checkup: some View {
        let found = brewery.checkup
        Row(symbol: "stethoscope", width: 216, name: "Checkup", detail: "Homebrew looks for problems", note: found.map { $0.isEmpty ? "All is well" : $0.count == 1 ? "Found 1 thing" : "Found \($0.count) things" } ?? "", noteColor: .ink) {
            if brewery.isChecking { spinner } else { Button(found == nil ? "Check" : "Check again") { Task { await brewery.runCheckup() } }.buttonStyle(TextButton()).accessibilityLabel(found == nil ? "Check Homebrew" : "Check Homebrew again") }
        }
        if let found, !found.isEmpty {
            line("Homebrew wrote these for people who use Terminal. If your apps work, you can leave them be.")
            ForEach(Array(found.enumerated()), id: \.offset) { _, text in
                // the first sentence may go on in the next line
                let title = text.prefixMatch(of: #/(?s).*?[.:](?=\n|$)/#)?.output ?? text[...], rest = text[title.endIndex...].drop(while: \.isNewline)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.replacing("\n", with: " ")).font(.crow(15, .black))
                    if !rest.isEmpty { Text(rest).font(.crow(14)).foregroundStyle(Color.quiet) }
                }
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 2) }
            }
        }
    }

    // MARK: The list

    private var list: some View {
        // without the sources, it can’t know which of them have an address of their own
        let canSave = brewery.housekeeping?.sources != nil && !brewery.list.isEmpty
        return Row(symbol: "list.bullet", name: "Your list of apps", detail: "To keep, or to take to another Mac", note: "", noteColor: .quiet) {
            Button("Save list…", action: save).buttonStyle(TextButton()).disabled(!canSave).opacity(canSave ? 1 : 0.35)
            if isReading { spinner } else { Button("Restore list…") { picking = true }.buttonStyle(TextButton()) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { if case .success(let file) = $0 { read(file) } }
        .alert(restoring?.isEmpty == false ? "Install what’s missing?" : "Nothing to install", isPresented: Binding { restoring != nil } set: { if !$0 { restoring = nil } }, presenting: restoring) { list in
            if !list.isEmpty { Button("Install") { brewery.restore(list) }; Button("Cancel", role: .cancel) {} }
        } message: { Text(plan($0)) }
    }
    private func save() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Brewfile"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try Data(brewery.list.utf8).write(to: file, options: .atomic) } catch { crow.complain(error.localizedDescription) }
    }
    private func read(_ file: URL) {
        isReading = true
        Task { do { restoring = try await brewery.missing(from: file) } catch { crow.complain(error.localizedDescription) }; isReading = false }
    }
    private func plan(_ list: AppList) -> String {
        // strangers first and with their full name, so none of them hides behind "and 5 more"
        let names = list.packages.filter { $0.source != nil }.map(\.token) + list.packages.filter { $0.source == nil }.map(\.name)
        var text = names.isEmpty ? list.isEmpty ? ["Everything Crow can read on this list is here already."] : [] : ["Homebrew adds \(few(names, 12))."]
        let strangers = list.strangers, isOne = strangers.count == 1
        if !strangers.isEmpty { text.append("\(strangers.formatted(.list(type: .and))) \(isOne ? "isn’t" : "aren’t") from Homebrew itself. Nobody at Homebrew checks \(isOne ? "it" : "them"), so only go on if you trust \(isOne ? "it" : "them").") }
        if list.skipped > 0 { text.append("Crow left out \(list.skipped == 1 ? "1 line" : "\(list.skipped.formatted()) lines") that it doesn’t understand or trust.") }
        return text.joined(separator: "\n\n")
    }

    // MARK: Services

    @ViewBuilder private func services(_ all: [Service]?) -> some View {
        Heading(name: "In the background", detail: "Tools that keep running while you do something else. One that you start also starts whenever you log in, until you stop it.") {}
        ForEach(all ?? []) { service in
            let (state, color): (String, Color) = switch service.state { case .running: ("Running", .ink); case .off: ("Off", .quiet); case .failed: ("Stopped working", .danger); case .administered: ("Run by an administrator", .quiet) }
            Row(symbol: "gearshape.fill", width: 216, name: service.name, detail: detail(service), note: state, noteColor: color) {
                if brewery.isBusy(Change(.start, name: service.name)) { spinner } else if service.state != .administered {
                    if case .failed = service.state, let log = service.log, FileManager.default.fileExists(atPath: log.path) { Button("Show log") { NSWorkspace.shared.activateFileViewerSelecting([log]) }.buttonStyle(TextButton(color: .quiet)).accessibilityLabel("Show the log of \(service.name) in Finder") }
                    if service.state != .running { Button("Start") { brewery.add(Change(.start, name: service.name)) }.buttonStyle(TextButton()).accessibilityLabel("Start \(service.name)") }
                    // one that did its job and ended still comes back at the next login
                    if service.state != .off { Button("Stop") { brewery.add(Change(.stop, name: service.name)) }.buttonStyle(TextButton(color: .danger)).accessibilityLabel("Stop \(service.name)") }
                    else if service.startsAtLogin { Button("Keep off") { brewery.add(Change(.stop, name: service.name)) }.buttonStyle(TextButton(color: .danger)).help("Don’t start it at login any more").accessibilityLabel("Keep \(service.name) from starting when you log in") }
                }
            }
        }
        if all?.isEmpty != false { line(all == nil ? Self.silence : "Nothing you installed does that.") }
    }
    private func detail(_ service: Service) -> String {
        let start = service.startsAtLogin ? "Starts when you log in" : "Doesn’t start by itself"
        return switch service.state { case .administered: "Crow can’t start or stop it"; case .failed(let code): "\(code.map { "Error \($0)" } ?? "It crashed"). \(start)"; default: start }
    }

    // MARK: Sources

    @ViewBuilder private func sources(_ all: [Source]?) -> some View {
        Heading(name: "Other sources", detail: "Apps and tools from outside Homebrew. Nobody at Homebrew checks them, so only add a source you trust.") {}
            .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { source in
                Button("Remove", role: .destructive) { brewery.add(Change(.disconnect, name: source.name)) }
            } message: { source in
                Text(!source.isElsewhere ? "Homebrew forgets what’s in it. You can add it again any time." : source.link.map { "Crow can’t add this one again, because it has an address of its own. Keep that if you might want it back: \($0)" } ?? "Homebrew deletes its folder for good. Crow can’t add this one again, and this may be the only copy.")
            }
        ForEach(all ?? []) { source in
            let used = brewery.inUse(source).count
            Row(symbol: "tray.full.fill", width: 216, name: source.name, detail: holds(source), note: used == 0 ? "Not in use" : used == 1 ? "You use 1 of them" : "You use \(used) of them", noteColor: .quiet) {
                if brewery.isBusy(Change(.disconnect, name: source.name)) { spinner }
                else {
                    if !source.apps.isEmpty || !source.tools.isEmpty { Button("Show") { show(source.name) }.buttonStyle(TextButton()).accessibilityLabel("Show what \(source.name) has") }
                    Button("Remove") { removing = source }.buttonStyle(TextButton(color: .danger)).disabled(used > 0).opacity(used > 0 ? 0.35 : 1).help(used > 0 ? "Uninstall what’s from it first" : "").accessibilityLabel("Remove \(source.name)")
                }
            }
        }
        if all == nil { line(Self.silence) }
        // websites tell people to type "brew tap someone/something"
        let change = Change(.connect, name: newcomer.trimmingCharacters(in: .whitespaces).replacing(#/^brew tap +/#, with: ""))
        HStack(spacing: 12) {
            Field(name: "Source to add, like someone/something", hint: "someone/something", text: $newcomer).padding(.horizontal, 14).frame(width: 300, height: 38).background(Color.line.opacity(0.55), in: .capsule).onSubmit { add(change) }
            Button("Add source") { add(change) }.buttonStyle(TextButton()).disabled(!change.isValid).opacity(change.isValid ? 1 : 0.35)
            if !newcomer.isEmpty, !change.isValid { Text("Type it like someone/something").font(.crow(15)).foregroundStyle(Color.quiet).lineLimit(1) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.vertical, 8)
    }
    private func add(_ change: Change) { if change.isValid { brewery.add(change); newcomer = "" } }
    private func holds(_ source: Source) -> String {
        func count(_ n: Int, _ what: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(what)" : "\(n.formatted()) \(what)s" }
        let parts = [count(source.apps.count, "app"), count(source.tools.count, "tool")].compactMap(\.self)
        return parts.isEmpty ? "Empty" : parts.joined(separator: " and ")
    }
}
