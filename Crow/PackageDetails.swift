import CrowCore
import SwiftUI

/// Opens everything Homebrew knows about one app or tool.
struct InfoButton: View {
    let package: Package
    @State private var isOpen = false
    var body: some View {
        Button { isOpen = true } label: { Image(systemName: "info.circle").font(.system(size: 16, weight: .bold)) }
            .buttonStyle(TextButton(color: .quiet)).help("About \(package.name)").accessibilityLabel("About \(package.name)")
            // without a light window, dark mode would put dark letters on a dark arrow and frame
            .popover(isPresented: $isOpen) { PackageDetails(package: package).preferredColorScheme(.light) }
    }
}

struct PackageDetails: View {
    @Environment(Brewery.self) private var brewery
    let package: Package

    var body: some View {
        // what's on this Mac says more than the catalogue does
        let mine = brewery.onThisMac(package), it = mine ?? package, needy = mine == nil ? [] : (brewery.installed ?? []).filter { $0.needs.contains(it.token) }
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(it.name).font(.crow(22, .black)).accessibilityAddTraits(.isHeader)
                        if !it.about.isEmpty { Text(it.about) }
                    }
                    if it.isRetired || it.isRetiring {
                        Text([it.isRetired ? "Homebrew stopped offering it, so there won’t be any more updates." : "Homebrew is going to stop offering it.", it.reason ?? ""].joined(separator: " ")).foregroundStyle(Color.danger)
                    }
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
                        fact("Version", version(it))
                        // some hours off for apps, so never let it be tomorrow. Starts again with every update, and Homebrew doesn’t notice when an app updates itself
                        fact("Last changed", it.arrived.map { min($0, .now).formatted(date: .long, time: .omitted) + (it.updatesItself ? " by Homebrew" : "") } ?? "")
                        // Homebrew doesn’t say where installer packages put things
                        if mine != nil, it.app != nil || !it.asksPassword { GridRow { label("Size"); SizeText(files: brewery.files(of: it)) } }
                        fact("From", it.source ?? "Homebrew")
                        fact("Needs", few(it.needs, 12))
                        fact("Needed by", few(needy.map(\.name), 12))
                    }
                    if let note = it.note {
                        VStack(alignment: .leading, spacing: 4) { Text("A note from Homebrew").font(.crow(15, .black)).accessibilityAddTraits(.isHeader); Text(note).textSelection(.enabled) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 360)
            if mine != nil || it.homepage != nil {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        if let page = it.homepage { Button("Website") { NSWorkspace.shared.open(page) }.buttonStyle(TextButton()).accessibilityLabel("Website of \(it.name)") }
                        Spacer(minLength: 0)
                        if let mine {
                            if brewery.isBusy(mine) { ProgressView().controlSize(.small).padding(.trailing, 12) }
                            else { Button(mine.isPinned ? "Allow updates again" : "Keep this version") { brewery.add(Change(mine.isPinned ? .release : .keep, [mine])) }.buttonStyle(TextButton()) }
                        }
                    }
                    if mine?.updatesItself == true { Text("It can still update itself.").foregroundStyle(Color.quiet).padding(.horizontal, 12).padding(.bottom, 10) }
                }
                .padding(.horizontal, 8).padding(.vertical, 4).background(Color.line.opacity(0.55))
            }
        }
        .frame(width: 380).font(.crow(15)).foregroundStyle(Color.ink).background(.white)
    }
    private func label(_ text: String) -> some View { Text(text).foregroundStyle(Color.quiet) }
    @ViewBuilder private func fact(_ name: String, _ value: String) -> some View { if !value.isEmpty { GridRow { label(name); Text(value).textSelection(.enabled) } } }
    private func version(_ it: Package) -> String {
        guard let mine = it.installed else { return it.app.map { FileManager.default.fileExists(atPath: $0.path) } == true ? "Homebrew has \(it.version)" : it.version }
        return (it.isPinned ? "Kept at \(mine)" : mine) + (it.version.isEmpty || it.version == mine ? "" : ". Homebrew has \(it.version)")
    }
}
