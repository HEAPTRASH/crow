import CrowCore
import SwiftUI

struct HomeView: View {
    @Environment(Lookout.self) private var lookout
    @Environment(Crow.self) private var crow
    @State private var picking = false
    @State private var peeking = false
    @State private var keeping: Threat?
    @State private var allowing: Act?

    var body: some View {
        Group {
            switch lookout.face {
            case .asleep: if crow.face == .asleep { noRules } else if !lookout.hasAccess { firstRun } else { napping }
            case .watching: allClear
            case .scanning: if peeking, catches > 0 { caught } else { scanning }
            case .caught: caught
            }
        }
        .besideCrow()
        .onAppear { lookout.homeIsShowing = true }.onDisappear { lookout.homeIsShowing = false }
        .onChange(of: crow.progress == nil) { peeking = false }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { if case .success(let urls) = $0 { crow.scan(urls, full: false) } }
        .confirmationDialog("Keep \(keeping?.file.lastPathComponent ?? "")?", isPresented: Binding { keeping != nil } set: { if !$0 { keeping = nil } }, presenting: keeping) { threat in
            Button("Keep it", role: .destructive) { crow.keep(threat) }
            Button("Keep it and report a false alarm") { crow.keep(threat); lookout.report { try Tip.falseAlarm(threat, version: $0) } }
        } message: { Text("It matches \($0.name). \($0.what). Crow won’t warn you about this file again unless it changes. \(reporting)") }
        .confirmationDialog("Let it run?", isPresented: Binding { allowing != nil } set: { if !$0 { allowing = nil } }, presenting: allowing) { act in
            Button("Let it run", role: .destructive) { crow.allow(act) }
            Button("Let it run and report a false alarm") { crow.allow(act); lookout.report { [name = act.name] in try Tip.falseAlarm(rule: name, version: $0) } }
        } message: { Text("\($0.what). Only do this if you know where it came from. If it was running in Terminal, type fg there to carry on. A report opens on GitHub in your browser. It says which rule paused it, not the command. Nothing is public until you send it.") }
    }

    @ViewBuilder private var allClear: some View {
        let checked = crow.lastCheck.flatMap { check in check.date > crow.lastScan?.date ?? .distantPast ? check : nil }
        if let checked {
            if checked.checked == 0, checked.unreadable > 0 {
                title("Couldn’t check it"); words("\(files(checked.unreadable)) you picked can’t be opened, so Crow doesn’t know if there’s a bug inside. A password does that, for example.")
            } else {
                title(found(checked) > 0 ? "All dealt with" : checked.unreadable > 0 ? "No bugs found" : "Clean")
                words("Crow checked \(checked.checked == 1 ? "the file" : "the \(files(checked.checked))") you picked and \(result(checked)).\(skipped(checked))")
            }
            if let file = crow.checkedFile {
                VStack(alignment: .leading, spacing: 0) {
                    SignerText(path: file.path, onlyIfSigned: true)
                    if found(checked) == 0, Tip.program(file) != nil {
                        Button("Think it’s a bug? Report it") { lookout.report { try Tip.missed(file, version: $0) } }.buttonStyle(TextButton()).padding(.horizontal, -12).help(reporting)
                    }
                }
            }
        } else if let scan = crow.lastScan {
            title("All clear"); words("Crow checked \(files(scan.checked)) \(scan.date.formatted(.relative(presentation: .named))) and \(result(scan)).\(skipped(scan))")
        } else {
            title("Ready to look"); words("Crow is watching for new files. It hasn’t checked the ones you already have.")
        }
        HStack(spacing: 10) {
            Button("Scan now") { lookout.scanEverything() }.buttonStyle(Pill(primary: true))
            Button("Check one file…") { picking = true }.buttonStyle(Pill())
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Watching Downloads, Desktop, Mail and running apps")
            if let date = lookout.bugListDate { Text("Bug list: \(crow.ruleCount) rules, updated \(date.formatted(.dateTime.day().month(.wide)))") }
            if let last = crow.lastScan { Text("Next full scan around \(max(.now, last.date + 7 * 86_400).formatted(.dateTime.day().month(.wide)))") }
        }
        .font(.crow(16)).padding(.top, 14)
    }
    private func found(_ scan: Crow.Scan) -> Int { scan.found ?? 0 }
    private func result(_ scan: Crow.Scan) -> String { found(scan) == 0 ? "found no bugs" : "found \(bugs(found(scan))). There’s nothing left to deal with" }
    /// Never let "all clear" hide files Crow couldn't open, like zips with a password.
    private func skipped(_ scan: Crow.Scan) -> String { scan.unreadable == 0 ? "" : " It couldn’t fully check \(files(scan.unreadable)), because they’re locked or won’t open." }

    @ViewBuilder private var scanning: some View {
        title("Having a good look")
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(crow.fraction == nil ? "\(files(crow.progress?.checked ?? 0)) so far" : files(crow.progress?.checked ?? 0)); Spacer()
                if let part = crow.fraction { Text(part.formatted(.percent.precision(.fractionLength(0)))) }
            }
            .monospacedDigit()
            if let part = crow.fraction {
                GeometryReader { Capsule().fill(Color.ink).frame(width: max(10, $0.size.width * part)) }
                    .frame(height: 10).padding(4).background(.white.opacity(0.6), in: .capsule).accessibilityHidden(true)
            }
            Text("Now in \(URL(filePath: crow.progress?.folder ?? "/").lastPathComponent)").font(.crow(16)).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: 420)
        HStack(spacing: 10) {
            if catches > 0 { Button("See \(bugs(catches)) so far") { peeking = true }.buttonStyle(Pill(primary: true)) }
            Button("Stop") { crow.stop() }.buttonStyle(Pill())
        }
    }

    private var catches: Int { crow.caught.count + crow.acts.count }
    private var verb: String { crow.acts.isEmpty ? "Quarantine" : crow.caught.isEmpty ? "Stop" : "Stop and quarantine" }

    @ViewBuilder private var caught: some View {
        title("Caught \(bugs(catches))")
        Group {
            if catches > 2 { ScrollView { caughtList }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 300) } else { caughtList }
        }
        .background(.white).clipShape(.rect(cornerRadius: 22))
        HStack(spacing: 10) {
            Button("\(verb) \(catches == 1 ? "it" : catches == 2 ? "both" : "all")") { crow.quarantineAll() }.buttonStyle(Pill(primary: true))
            if !crow.caught.isEmpty { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(crow.caught.map(\.file)) }.buttonStyle(Pill()) }
        }
    }

    private var caughtList: some View {
        VStack(spacing: 0) {
            ForEach(crow.acts) { act in
                if act.id != crow.acts.first?.id { Divider().overlay(Color(0xF3E3DC)) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(act.name).font(.crow(17, .black)); Spacer()
                        Button("Let it run") { allowing = act }.buttonStyle(TextButton(color: .danger)).accessibilityLabel("Let \(act.name) run")
                    }
                    Text("\(act.what). Crow paused it.").font(.crow(15)).fixedSize(horizontal: false, vertical: true)
                    Text(act.command).font(.system(size: 13, design: .monospaced)).foregroundStyle(Color.quiet).lineLimit(3).textSelection(.enabled).help(String(act.command.prefix(2000)))
                    Text("Did a website tell you to paste a command? Don’t type your password.").font(.crow(15)).foregroundStyle(Color.danger).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 18).padding(.trailing, 8).padding(.bottom, 14).padding(.top, 6)
            }
            ForEach(crow.caught) { threat in
                if threat != crow.caught.first || !crow.acts.isEmpty { Divider().overlay(Color(0xF3E3DC)) }
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(threat.file.lastPathComponent).font(.crow(17, .black)).lineLimit(2)
                        Text("\(threat.name). \(threat.what)").font(.crow(15))
                        if crow.isPaused(threat) { Text("It was running, so Crow paused it").font(.crow(15)).foregroundStyle(Color.danger) }
                        SignerText(path: threat.file.path, onlyIfSigned: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).help(threat.file.path)
                    Button("Keep") { keeping = threat }.buttonStyle(TextButton(color: .danger)).accessibilityLabel("Keep \(threat.file.lastPathComponent)")
                }
                .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 14)
            }
        }
    }

    @ViewBuilder private var firstRun: some View {
        title("Crow is still asleep"); words("It can’t check your files until you allow it. Everything is checked on this Mac.")
        VStack(alignment: .leading, spacing: 10) { step(1, "Open Full Disk Access"); step(2, "Switch Crow on") }
        HStack(spacing: 10) {
            Button("Open System Settings") { Lookout.openPrivacySettings() }.buttonStyle(Pill(primary: true))
            Button("Reopen Crow") { Lookout.reopen() }.buttonStyle(Pill()).help("If Crow is already switched on and still asleep")
        }
    }
    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 12) { Text("\(n)").font(.crow(17, .black)).frame(width: 32, height: 32).background(.white, in: .circle); Text(text) }.accessibilityElement(children: .combine)
    }
    @ViewBuilder private var napping: some View {
        title("Shh, napping"); words("Crow isn’t checking new files until \((crow.napUntil ?? .now).formatted(date: .omitted, time: .shortened)).")
        Button("Wake up") { crow.nap(until: nil) }.buttonStyle(Pill(primary: true))
    }
    @ViewBuilder private var noRules: some View {
        title("No bug list"); words("Crow uses the malware list built into macOS and can’t find it on this Mac, so nothing is being checked. Updating macOS should bring it back.")
    }
}
