import CrowCore
import ServiceManagement
import SwiftUI

struct MenuPanel: View {
    @Environment(Lookout.self) private var lookout
    @Environment(Crow.self) private var crow
    @Environment(Brewery.self) private var brewery
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var active
    @State private var open: Set<String> = []

    var body: some View {
        let mood = Mood.of(lookout.face)
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.crow(28, .black)); Text(detail).font(.crow(15)).lineLimit(1)
                Mascot(mood: mood).frame(width: 190).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 18).padding(.top, 14).frame(maxWidth: .infinity, alignment: .leading).background { Scenery(mood: mood, focus: 0.5).clipShape(.rect(cornerRadius: 20)) }
            if lookout.hasAccess, crow.face != .asleep {
                HStack(spacing: 8) {
                    if crow.progress == nil { Button("Scan now") { lookout.scanEverything() }.buttonStyle(Wide(primary: true)) } else { Button("Stop") { crow.stop() }.buttonStyle(Wide(primary: true)) }
                    if crow.isNapping { Button("Wake up") { crow.nap(until: nil) }.buttonStyle(Wide()) } else { Button("Nap for 1 hour") { crow.nap(until: .now + 3600) }.buttonStyle(Wide()) }
                }
            }
            HStack {
                Button("Open Crow", action: openCrow)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(TextButton(color: .ink))
            // comes and goes while the panel is open, so it's at the end, where it can't push a button under someone's pointer
            homebrew
        }
        .padding(16).frame(width: 340).font(.crow(16)).foregroundStyle(Color.ink).background(mood.hill).environment(\.colorScheme, .light)
        .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications)) { open = Set($0.compactMap { $0.bundleURL?.path }) }
        // macOS may keep the panel around after it closes, and then only its window says that it’s open again
        .task(id: active == .key) { await brewery.refresh(quietly: true) }
    }
    /// Only there if Homebrew has something to say.
    @ViewBuilder private var homebrew: some View {
        let count = brewery.updates.count
        if let doing = brewery.doing {
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(doing).font(.crow(15)).lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle); Spacer(minLength: 0) }.modifier(Strip())
        } else if !crow.problems.isEmpty {
            HStack { Text("Something didn’t work").font(.crow(16, .heavy)); Spacer(minLength: 0); Button("See what", action: openCrow).buttonStyle(TextButton()).padding(.trailing, -12) }.modifier(Strip())
        } else if count > 0 {
            HStack {
                Text(count == 1 ? "1 update" : "\(count) updates").font(.crow(16, .heavy)); Spacer(minLength: 0)
                if brewery.ready(except: open).isEmpty { Text("Open Crow to see \(count == 1 ? "it" : "them")").font(.crow(15)) } else { Button(count == 1 ? "Update" : "Update everything") { brewery.updateAll(except: open) }.buttonStyle(TextButton()).padding(.trailing, -12).help(brewery.leftOut) }
            }
            .modifier(Strip())
        }
    }
    private func openCrow() { openWindow(id: "main"); NSApp.activate() }
    private struct Strip: ViewModifier { func body(content: Content) -> some View { content.padding(.horizontal, 18).frame(minHeight: 46).background(.white.opacity(0.55), in: .capsule) } }
    private var headline: String {
        switch lookout.face {
        case .asleep: crow.isNapping ? "Napping" : "Asleep"
        case .watching: crow.lastScan == nil ? "Watching" : "All clear"
        case .scanning: "Scanning"
        case .caught: "Caught \(bugs(crow.caught.count + crow.acts.count))"
        }
    }
    private var detail: String {
        switch lookout.face {
        case .asleep: crow.isNapping ? "Until \((crow.napUntil ?? .now).formatted(date: .omitted, time: .shortened))" : "Open Crow to wake it up"
        case .watching: crow.lastScan.map { "Last scan \($0.date.formatted(.relative(presentation: .named)))" } ?? "No full scan yet"
        case .scanning: "\(files(crow.progress?.checked ?? 0)) so far"
        case .caught: crow.acts.first?.name ?? crow.caught.first?.file.lastPathComponent ?? ""
        }
    }
    private struct Wide: ButtonStyle {
        var primary = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.crow(16, .heavy)).frame(maxWidth: .infinity, minHeight: 46).foregroundStyle(primary ? .white : Color.ink)
                .background(primary ? Color.ink : .white, in: .capsule).opacity(configuration.isPressed ? 0.7 : 1).contentShape(.capsule)
        }
    }
}

struct SettingsView: View {
    @Environment(Lookout.self) private var lookout
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        Form {
            Toggle("Open Crow when you log in", isOn: $opensAtLogin)
                .onChange(of: opensAtLogin) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = nil } catch { problem = error.localizedDescription; opensAtLogin = !on }
                }
            if let problem { Text(problem).foregroundStyle(.red) }
            LabeledContent("Full Disk Access") {
                if lookout.hasAccess { Text("On") } else { Button("Turn on…") { Lookout.openPrivacySettings() } }
            }
            LabeledContent("Bug list") {
                VStack(alignment: .trailing) {
                    Text(lookout.bugListDate.map { "Updated \($0.formatted(.dateTime.day().month(.wide).hour().minute()))" } ?? "Missing")
                    if let problem = lookout.updateProblem { Text("Couldn’t check for a newer one: \(problem)").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                }
            }
            Section { } footer: {
                Text("Crow is free software under the GPL-3.0. It uses Apple’s malware lists, [Elastic’s Mac rules](https://github.com/elastic/protections-artifacts) (Elastic License 2.0), the YARA engine, checks from KnockKnock and ReiKey by [Objective-See](https://objective-see.org), and safe-cleaning advice from [Mole](https://github.com/tw93/Mole).").font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped).frame(width: 440).fixedSize(horizontal: false, vertical: true)
    }
}
