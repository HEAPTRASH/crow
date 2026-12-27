import CrowCore
import SwiftUI

func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
/// Names and IDs of open apps, whose files Crow leaves alone.
private var openApps: Set<String> { Set(NSWorkspace.shared.runningApplications.flatMap { [$0.bundleIdentifier, $0.localizedName].compactMap { $0 } }) }

extension Junk.Kind {
    var name: String { switch self { case .caches: "App caches"; case .logs: "App logs"; case .developer: "Developer files"; case .installers: "Old installers"; case .trash: "Trash" } }
    var what: String {
        switch self {
        case .caches: "Apps make these again"
        case .logs: "Notes apps keep about themselves"
        case .developer: "Your next build or install will be slower"
        case .installers: "Downloaded over 30 days ago"
        case .trash: "Everything you already threw away"
        }
    }
}

struct CleanView: View {
    enum Page { case tidy, apps, bigFiles }
    @Environment(Tidy.self) private var tidy
    @Binding var page: Page
    @State private var sure = false
    @State private var peeking: Junk.Kind?

    var body: some View {
        switch page {
        case .tidy: steps.besideCrow()
        case .apps: AppsView { page = .tidy }
        case .bigFiles: BigFilesView { page = .tidy }
        }
    }

    @ViewBuilder private var steps: some View {
        switch tidy.step {
        case .start:
            title("Let’s tidy up"); words("Crow finds files your apps can make again, like caches and logs. You decide what goes.")
            Button("Look for junk") { look() }.buttonStyle(Pill(primary: true))
            others
        case .looking:
            title("Rummaging around"); words("Adding up sizes. This can take a minute."); ProgressView().controlSize(.small)
        case .found(let junk):
            if junk.isEmpty {
                title("Spotless"); words("There’s nothing worth sweeping up."); others
            } else {
                let picked = junk.filter { tidy.picked.contains($0.kind) }.reduce(0) { $0 + $1.size }
                title("Found \(size(junk.reduce(0) { $0 + $1.size }))", 46)
                VStack(spacing: 0) { ForEach(junk) { pile in if pile.kind != junk[0].kind { Divider().overlay(Color(0xDDF3E6)) }; row(pile) } }.background(.white).clipShape(.rect(cornerRadius: 22))
                HStack(spacing: 10) {
                    Button(picked == 0 ? "Sweep up" : "Sweep up \(size(picked))") { sure = true }.buttonStyle(Pill(primary: true)).disabled(picked == 0).opacity(picked == 0 ? 0.4 : 1)
                    Button("Not now") { tidy.startOver() }.buttonStyle(Pill())
                }
                .confirmationDialog("Sweep up \(size(picked))?", isPresented: $sure) {
                    Button("Sweep it up", role: .destructive) { Task { await tidy.clean(running: openApps) } }
                } message: { Text(tidy.picked.contains(.installers) && junk.contains { $0.kind == .installers } ? "Old installers go to the Trash. You can’t undo the rest." : "You can’t undo this.") }
            }
        case .cleaning:
            title("Sweeping up"); words("Almost there."); ProgressView().controlSize(.small)
        case .done(let result):
            title("All tidy"); words(summary(result))
            Button("Done") { tidy.startOver() }.buttonStyle(Pill(primary: true))
        }
    }
    private var others: some View {
        HStack(spacing: 10) {
            Button("Uninstall an app") { page = .apps }.buttonStyle(Pill())
            Button("Find big files") { page = .bigFiles }.buttonStyle(Pill())
        }
    }
    private func look() { Task { await tidy.look(running: openApps) } }

    private func row(_ pile: Junk) -> some View {
        @Bindable var tidy = tidy
        return HStack(spacing: 6) {
            Toggle(isOn: Binding { tidy.picked.contains(pile.kind) } set: { if $0 { tidy.picked.insert(pile.kind) } else { tidy.picked.remove(pile.kind) } }) {
                VStack(alignment: .leading, spacing: 1) { Text(pile.kind.name).font(.crow(17, .black)); Text(pile.kind.what).font(.crow(14)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }.padding(.leading, 6)
            }
            .toggleStyle(.checkbox).controlSize(.large).tint(.ink).frame(maxWidth: .infinity, alignment: .leading)
            Button(size(pile.size)) { peeking = pile.kind }.buttonStyle(TextButton()).monospacedDigit().accessibilityLabel("\(size(pile.size)). See what’s in \(pile.kind.name)")
                .popover(isPresented: Binding { peeking == pile.kind } set: { if !$0 { peeking = nil } }) {
                    List(pile.items) { item in HStack { Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(item.url.path); Spacer(); Text(size(item.size)).monospacedDigit().foregroundStyle(.secondary) } }.frame(width: 380, height: 300)
                }
        }
        .padding(.leading, 18).padding(.trailing, 6).padding(.vertical, 9)
    }
    private func summary(_ result: Cleaner.Result) -> String {
        var text = "Crow freed \(size(result.freed))."
        if result.trashed > 0 { text += " Another \(size(result.trashed)) of old installers is in the Trash." }
        if !result.failed.isEmpty { text += " \(result.failed.count == 1 ? "One thing" : "\(result.failed.count) things") wouldn’t go: \(result.failed.prefix(3).map(\.lastPathComponent).joined(separator: ", "))\(result.failed.count > 3 ? " and more" : "")." }
        return text
    }
}

/// Adding up an app can take a moment, so it happens in the background.
struct SizeText: View {
    let files: [URL]
    @State private var bytes: Int64?
    var body: some View {
        Text(bytes.map(size) ?? "").font(.crow(15)).monospacedDigit()
            .task(id: files) { bytes = await Task.detached(priority: .utility) { [files] in files.reduce(0) { $0 + Cleaner.size($1) } }.value }
    }
}

private struct AppsView: View {
    @Environment(Tidy.self) private var tidy
    @Environment(Crow.self) private var crow
    let back: () -> Void
    @State private var apps: [InstalledApp]?
    @State private var leaving: (app: InstalledApp, files: [Clutter], size: Int64)?

    var body: some View {
        ListPage(title: "Uninstall an app", help: "Crow also finds the settings and caches it would leave behind. Everything goes to the Trash.") {
            Button("Back", action: back).buttonStyle(Pill())
        } rows: {
            if let apps {
                let open = openApps
                ForEach(apps) { app in
                    let isOpen = open.contains(app.id)
                    Row(icon: app.url, name: app.name, detail: app.url.deletingLastPathComponent().path, note: isOpen ? "It’s open. Quit it first" : "", noteColor: .quiet) {
                        SizeText(files: [app.url]).foregroundStyle(Color.quiet).frame(width: 80, alignment: .trailing)
                        Button("Uninstall") { pick(app) }.buttonStyle(TextButton(color: .danger)).disabled(isOpen).opacity(isOpen ? 0.35 : 1).accessibilityLabel("Uninstall \(app.name)")
                    }
                }
            } else { ProgressView().controlSize(.small).padding(24) }
        }
        .task { await load() }
        .confirmationDialog("Uninstall \(leaving?.app.name ?? "")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }) {
            Button("Move to Trash", role: .destructive) { if let leaving { uninstall(leaving.app, leaving.files) } }
        } message: {
            if let leaving { Text("\(size(leaving.size)) in total\(leaving.files.isEmpty ? "." : ", including:\n" + leaving.files.prefix(8).map { "~/Library/" + $0.url.pathComponents.suffix(2).joined(separator: "/") }.joined(separator: "\n") + (leaving.files.count > 8 ? "\nand \(leaving.files.count - 8) more" : ""))") }
        }
    }
    private func load() async { let cleaner = tidy.cleaner; apps = await Task.detached { cleaner.apps() }.value }
    private func pick(_ app: InstalledApp) {
        let cleaner = tidy.cleaner
        Task { leaving = await Task.detached { let files = cleaner.leftovers(of: app); return (app, files, Cleaner.size(app.url) + files.reduce(0) { $0 + $1.size }) }.value }
    }
    private func uninstall(_ app: InstalledApp, _ files: [Clutter]) {
        let cleaner = tidy.cleaner
        Task {
            let stuck = await Task.detached { cleaner.uninstall(app, with: files) }.value
            if stuck.contains(app.url) { crow.complain("macOS wouldn’t let Crow move \(app.name). Drag it to the Trash in Finder, which can ask for your password.") } else if !stuck.isEmpty { crow.complain("\(app.name) is in the Trash, but these stayed: \(stuck.map(\.lastPathComponent).joined(separator: ", ")).") }
            await load()
        }
    }
}

private struct BigFilesView: View {
    @Environment(Tidy.self) private var tidy
    @Environment(Crow.self) private var crow
    let back: () -> Void
    @State private var found: [Clutter]?

    var body: some View {
        ListPage(title: found?.isEmpty == true ? "No big files" : "Big files", help: "Over 100 MB, largest first. Crow can’t tell which ones you need.") {
            Button("Back", action: back).buttonStyle(Pill())
        } rows: {
            if let found {
                ForEach(found) { file in
                    let name = file.url.lastPathComponent
                    Row(icon: file.url, name: name, detail: (file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath, note: "", noteColor: .quiet) {
                        Text(size(file.size)).font(.crow(15)).foregroundStyle(Color.quiet).monospacedDigit().frame(width: 80, alignment: .trailing)
                        Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }.buttonStyle(TextButton()).accessibilityLabel("Show \(name) in Finder")
                        Button("Trash") { do { try tidy.cleaner.discard(file); self.found?.removeAll { $0 == file } } catch { crow.complain(error.localizedDescription) } }.buttonStyle(TextButton(color: .danger)).accessibilityLabel("Move \(name) to the Trash")
                    }
                }
            } else { ProgressView().controlSize(.small).padding(24) }
        }
        .task { found = await tidy.cleaner.bigFiles() }
    }
}
