import CrowCore
import ServiceManagement
import SwiftUI

/// Said before every report.
let reporting = "A report opens on GitHub in your browser with the file’s fingerprint, not its name. Nothing is public until you send it."

/// A title, a line of help, one action and a white card of rows.
struct ListPage<Action: View, Rows: View>: View {
    let title: String, help: String
    @ViewBuilder var action: Action
    @ViewBuilder var rows: Rows
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.crow(46, .black)).accessibilityAddTraits(.isHeader)
                    Text(help)
                }
                Spacer(); action
            }
            ScrollView { LazyVStack(spacing: 0) { rows }.background(.white).clipShape(.rect(cornerRadius: 22)) }.scrollBounceBehavior(.basedOnSize).contentMargins(.bottom, 24)
        }
        .padding(.horizontal, 40).padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct Row<Buttons: View>: View {
    var icon: URL?
    /// Drawn when there is no icon.
    var symbol: String?
    /// Room for the buttons, so the notes line up in rows with different ones.
    var width: CGFloat?
    let name: String, detail: String, note: String, noteColor: Color
    @ViewBuilder var buttons: Buttons
    var body: some View {
        HStack(spacing: 12) {
            if let icon { Image(nsImage: NSWorkspace.shared.icon(forFile: icon.path)).resizable().frame(width: 34, height: 34).accessibilityHidden(true) }
            else if let symbol { Image(systemName: symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(Color.link).frame(width: 34, height: 34).background(Color.line, in: .rect(cornerRadius: 9)).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.crow(16, .black)).lineLimit(1)
                Text(detail).font(.crow(15)).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading).help(detail)
            Text(note).font(.crow(15)).foregroundStyle(noteColor).lineLimit(1).frame(width: 190, alignment: .leading).help(note)
            HStack(spacing: 0) { buttons }.frame(minWidth: width, minHeight: 44, alignment: .trailing)
        }
        .padding(.leading, 22).padding(.trailing, 10).padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 2) }
    }
}

/// Starts a new part of a page.
struct Heading<Buttons: View>: View {
    let name: String, detail: String
    @ViewBuilder var buttons: Buttons
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.crow(17, .black)).accessibilityAddTraits(.isHeader)
                Text(detail).font(.crow(15)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons
        }
        .padding(.leading, 22).padding(.trailing, 10).padding(.vertical, 9).background(Color.line.opacity(0.55))
    }
}

struct QuarantineView: View {
    @Environment(Crow.self) private var crow
    @Environment(Lookout.self) private var lookout
    @State private var restoring: Captive?
    @State private var deleting: [Captive] = []

    var body: some View {
        ListPage(title: crow.captives.isEmpty ? "Nobody locked up" : "\(bugs(crow.captives.count)) locked up",
                 help: crow.captives.isEmpty ? "Bugs you quarantine end up here." : "They can’t open or run. Crow deletes each one after 30 days.") {
            if !crow.captives.isEmpty { Button("Delete all") { deleting = crow.captives }.buttonStyle(Pill()) }
        } rows: {
            ForEach(crow.captives) { c in
                let name = c.threat.file.lastPathComponent
                Row(name: name, detail: "\(c.threat.name). \(c.threat.what)", note: c.caught.formatted(.dateTime.day().month().hour().minute()), noteColor: .ink) {
                    Button("Restore") { restoring = c }.buttonStyle(TextButton()).accessibilityLabel("Restore \(name)")
                    Button("Delete") { deleting = [c] }.buttonStyle(TextButton(color: .danger)).accessibilityLabel("Delete \(name)")
                }
            }
        }
        .confirmationDialog("Put \(restoring?.threat.file.lastPathComponent ?? "") back?", isPresented: Binding { restoring != nil } set: { if !$0 { restoring = nil } }, presenting: restoring) { c in
            Button("Put it back", role: .destructive) { crow.release(c) }
            Button("Put it back and report a false alarm") {
                crow.release(c)
                // if that failed, something else may be in its old place
                if !crow.captives.contains(where: { $0.id == c.id }) { lookout.report { try Tip.falseAlarm(c.threat, version: $0) } }
            }
        } message: { Text("It matches \($0.threat.name). \($0.threat.what). Crow won’t warn you about it again unless it changes. \(reporting)") }
        .confirmationDialog(deleting.count == 1 ? "Delete \(deleting[0].threat.file.lastPathComponent)?" : "Delete all \(deleting.count) bugs?", isPresented: Binding { !deleting.isEmpty } set: { if !$0 { deleting = [] } }) {
            Button("Delete", role: .destructive) { deleting.forEach(crow.delete) }
        } message: { Text("You can’t undo this.") }
    }
}

struct StartupView: View {
    @Environment(Crow.self) private var crow

    var body: some View {
        ListPage(title: crow.startup.count == 1 ? "1 thing starts with your Mac" : "\(crow.startup.count) things start with your Mac",
                 help: "Most Mac malware hides here. Crow tells you when something new shows up.") {
            Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(Pill())
        } rows: {
            ForEach(crow.startup.sorted { risk($0) > risk($1) }) { item in
                Row(name: item.label, detail: item.program, note: item.signer.text, noteColor: item.signer.color) {
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([item.source]) }.buttonStyle(TextButton()).accessibilityLabel("Show \(item.label) in Finder")
                }
            }
        }
        }
    private func risk(_ item: StartupItem) -> Int { switch item.signer { case .nobody: 2; case .missing: 1; default: 0 } }
}

struct PrivacyView: View {
    @Environment(Crow.self) private var crow

    var body: some View {
        let count = crow.snoops.count
        ListPage(title: count == 0 ? "Nobody’s listening" : count == 1 ? "1 app is paying attention" : "\(count) apps are paying attention",
                 help: "Apps that read your keyboard or use your microphone or camera right now. Crow tells you about new ones.") {
            Button("Open Privacy Settings") { Lookout.openPrivacySettings("Privacy") }.buttonStyle(Pill())
        } rows: {
            ForEach(crow.snoops) { snoop in
                if snoop.sense == .camera {
                    Row(name: snoop.sense.does, detail: "macOS doesn’t say which app is using it", note: "", noteColor: .quiet) {}
                } else {
                    let name = programName(snoop.program), file = URL(filePath: snoop.program)
                    Row(name: name, detail: name + " " + snoop.sense.does, note: "", noteColor: .quiet) {
                        SignerText(path: snoop.program).frame(maxWidth: 220, alignment: .leading)
                        Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([file.outermostApp ?? file]) }.buttonStyle(TextButton()).accessibilityLabel("Show \(name) in Finder")
                    }
                }
            }
        }
    }
}
