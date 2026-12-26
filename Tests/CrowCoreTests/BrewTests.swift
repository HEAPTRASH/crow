import Foundation
import os
import Testing
@testable import CrowCore

struct BrewTests {
    static let installed = Data(#"""
    {"formulae":[
      {"name":"openssl@3","full_name":"openssl@3","tap":"homebrew/core","desc":"Cryptography toolkit","homepage":"https://openssl-library.org","versions":{"stable":"3.6.6"},"installed":[{"version":"3.6.5","installed_on_request":false,"runtime_dependencies":[]}],"pinned":false,"outdated":true,"disabled":false},
      {"name":"wireshark","full_name":"wireshark","tap":"homebrew/core","desc":null,"homepage":"javascript:alert(1)","versions":{"stable":"4.6"},"installed":[{"version":"4.6","installed_on_request":true,"runtime_dependencies":[{"full_name":"openssl@3"}]}],"pinned":true,"outdated":true,"disabled":false},
      {"name":"webclaw","full_name":"0xMassi/webclaw/webclaw","tap":"0xmassi/webclaw","desc":"Not from Homebrew","homepage":"https://example.com","versions":{"stable":"2"},"installed":[{"version":"1","installed_on_request":true,"runtime_dependencies":null}],"pinned":false,"outdated":true,"disabled":false}],
     "casks":[
      {"token":"anydesk","full_token":"anydesk","tap":"homebrew/cask","name":["AnyDesk"],"desc":"Remote desktop","homepage":"https://anydesk.com/","version":"9.8.2","installed":"9.8.0","bundle_short_version":"9.8.1","auto_updates":null,"pinned":false,"outdated":true,"disabled":false,
       "artifacts":[{"uninstall":[{"quit":["a","b"],"delete":["/Library/LaunchDaemons/a.plist"]}]},{"app":["AnyDesk.app"],"target":"/Applications/AnyDesk.app"},{"preflight":null}]},
      {"token":"agy","full_token":"agy","tap":"homebrew/cask","name":[],"desc":"A command","homepage":null,"version":"1.6.4,4620199824064512","installed":"1.0.7,54369","bundle_short_version":null,"auto_updates":true,"pinned":false,"outdated":false,"disabled":false,"artifacts":[{"binary":["/x/agy"],"target":"/opt/homebrew/bin/agy"}]}]}
    """#.utf8)
    static let casks = Data(#"""
    [{"token":"firefox","full_token":"firefox","tap":"homebrew/cask","name":["Mozilla Firefox"],"desc":"Web browser","homepage":"https://www.mozilla.org/","version":"150.0","auto_updates":true,"disabled":false,"artifacts":[{"app":["Firefox.app"],"target":"/Applications/Firefox.app"}]},
     {"token":"firefoxpwa","full_token":"firefoxpwa","tap":"homebrew/cask","name":["PWAs for Firefox"],"desc":"Web apps","homepage":"https://x.org/","version":"2","disabled":false,"artifacts":[{"pkg":["a.pkg"]}]},
     {"token":"zen","full_token":"zen","tap":"homebrew/cask","name":["Zen"],"desc":"Browser based on Firefox","homepage":"https://zen.org/","version":"1","disabled":false,"artifacts":[{"app":["Zen.app",{"target":"Zen Browser.app"}],"target":"/Applications/Zen Browser.app"}]},
     {"token":"gone","full_token":"gone","tap":"homebrew/cask","name":["Firefox Gone"],"desc":"Old","homepage":"https://x.org/","version":"1","disabled":true,"artifacts":[]}]
    """#.utf8)
    static let tools = Data(#"[{"name":"wget","full_name":"wget","tap":"homebrew/core","desc":"Internet file retriever","homepage":"https://gnu.org/","versions":{"stable":"1.25"},"installed":[],"disabled":false}]"#.utf8)
    static let counts = Data(#"{"category":"cask_install","formulae":{"firefox":[{"cask":"firefox","count":"12,345"}],"zen":[{"cask":"zen","count":"20,000"}],"firefoxpwa":[{"cask":"firefoxpwa","count":"9"}]}}"#.utf8)
    static let toolCounts = Data(#"{"formulae":{"wget":[{"formula":"wget","count":"99,000"}]}}"#.utf8)

    /// A stand-in for Homebrew that writes down how it was called.
    private func brew(_ nest: Nest, _ script: String) throws -> Brew {
        try nest.file("installed.json", String(decoding: Self.installed, as: UTF8.self))
        let program = try nest.file("bin/brew", "#!/bin/sh\ncd '\(nest.dir.path)'\necho \"$@\" >> calls\n[ \"$1\" = info ] && { cat installed.json; exit 0; }\n\(script)\n", mode: 0o755)
        return Brew(program: program, helper: URL(filePath: "/Applications/Crow.app/Contents/MacOS/Crow"))
    }
    private func calls(_ nest: Nest) -> [String] { ((try? String(contentsOf: nest.dir.appending(path: "calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    private func package(_ token: String, _ kind: Package.Kind = .app) -> Package { Package(kind: kind, token: token, name: token) }

    // MARK: Reading

    @Test func readsWhatIsInstalled() throws {
        let all = try Package.installed(from: Self.installed)
        #expect(all.map(\.id) == ["app/anydesk", "app/agy", "tool/openssl@3", "tool/wireshark", "tool/0xMassi/webclaw/webclaw"])
        let desk = all[0], agy = all[1], ssl = all[2], shark = all[3], claw = all[4]
        #expect(desk.name == "AnyDesk" && desk.installed == "9.8.1" && desk.version == "9.8.2" && desk.canUpdate)
        #expect(desk.app == URL(filePath: "/Applications/AnyDesk.app") && desk.asksPassword)
        #expect(agy.name == "agy" && agy.installed == "1.0.7" && agy.version == "1.6.4" && agy.app == nil && !agy.asksPassword && !agy.canUpdate)
        #expect(!ssl.wasAskedFor && shark.wasAskedFor && shark.needs == ["openssl@3"])
        #expect(!shark.canUpdate, "kept at its version on purpose")
        #expect(shark.homepage == nil, "only web pages can be opened")
        #expect(claw.source == "0xMassi/webclaw" && ssl.source == nil)
    }
    @Test func readsTheCatalogue() throws {
        let all = try Package.catalogue(casks: Self.casks, tools: Self.tools, counts: [Self.counts, Self.toolCounts])
        #expect(!all.contains { $0.token == "gone" }, "Homebrew won’t install it any more")
        #expect(all.first { $0.token == "zen" }?.app?.path == "/Applications/Zen Browser.app")
        #expect(all.first { $0.token == "firefoxpwa" }?.asksPassword == true)
        #expect(Package.search("firefox", in: all).map(\.token) == ["firefox", "firefoxpwa", "zen"], "names before descriptions")
        #expect(Package.search("  Internet FILE ", in: all).map(\.token) == ["wget"])
        #expect(Package.search("", in: all).map(\.token) == ["zen", "firefox", "firefoxpwa"], "popular apps when nothing is typed")
        #expect(Package.search("firefox nothing", in: all).isEmpty)

        func app(_ token: String, _ name: String, _ popularity: Int) -> Package { var it = Package(kind: .app, token: token, name: name); it.popularity = popularity; return it }
        let chromes = [app("chrome-remote", "Chrome Remote", 5), app("google-chrome", "Google Chrome", 900), app("monochrome", "Monochrome", 5_000)]
        #expect(Package.search("chrome", in: chromes).map(\.token) == ["google-chrome", "chrome-remote", "monochrome"], "any word can match, the popular one wins")
    }
    @Test func tellsVersionsOfTheSameAppApart() throws {
        let json = String(decoding: Self.casks, as: UTF8.self).replacing(#""token":"zen","full_token":"zen""#, with: #""token":"zen@beta","full_token":"zen@beta""#)
        #expect(try Package.catalogue(casks: Data(json.utf8), tools: Self.tools, counts: [Self.counts, Self.toolCounts]).first { $0.token == "zen@beta" }?.name == "Zen (beta)")
        let named = json.replacing("zen@beta", with: "zen@dev-edition").replacing(#""name":["Zen"]"#, with: #""name":["Zen Dev Edition"]"#)
        #expect(try Package.catalogue(casks: Data(named.utf8), tools: Self.tools, counts: [Self.counts, Self.toolCounts]).first { $0.token == "zen@dev-edition" }?.name == "Zen Dev Edition")
    }
    @Test func keepsTheCatalogueForADay() async throws {
        let nest = try Nest(), asked = OSAllocatedUnfairLock(initialState: 0)
        let catalogue = Catalogue(file: nest.dir.appending(path: "a/catalogue")) { url in
            asked.withLock { $0 += 1 }   // four at once
            return url.path.contains("analytics") ? (url.path.contains("cask") ? Self.counts : Self.toolCounts) : url.path.contains("cask") ? Self.casks : Self.tools
        }
        #expect(try await catalogue.load().count == 4 && asked.withLock { $0 } == 4)
        #expect(try await catalogue.load().count == 4 && asked.withLock { $0 } == 4, "no second download")
        #expect(try await catalogue.load(now: .now + 90_000).count == 4 && asked.withLock { $0 } == 8)
        let offline = Catalogue(file: catalogue.file) { _ in throw URLError(.notConnectedToInternet) }
        #expect(try await offline.load(now: .now + 200_000).count == 4, "an old list beats none")
        await #expect(throws: URLError.self) { try await Catalogue(file: nest.dir.appending(path: "none")) { _ in throw URLError(.notConnectedToInternet) }.load() }
    }

    // MARK: Asking Homebrew

    @Test func asksForExactlyOneThing() {
        #expect(Change(.install, [package("iina")]).arguments == ["install", "--cask", "--", "iina"])
        #expect(Change(.adopt, [package("iina")]).arguments == ["install", "--cask", "--adopt", "--", "iina"])
        #expect(Change(.update, [package("jq", .tool), package("0xMassi/webclaw/webclaw", .tool)]).arguments == ["upgrade", "--formula", "--", "jq", "0xMassi/webclaw/webclaw"])
        #expect(Change(.uninstall, [package("openssl@3", .tool)]).arguments == ["uninstall", "--formula", "--force", "--", "openssl@3"], "every version of it")
        #expect(Change(.uninstall, [package("iina")]).arguments == ["uninstall", "--cask", "--", "iina"])
        #expect(Change(.repair, [package("iina")]).arguments == ["reinstall", "--cask", "--", "iina"])
    }
    @Test(arguments: ["--force", "../x", "a b", "", "a;b", "a/b", "/etc/x.rb", "a/../b", "x/y/z/w", "a\nb", "https://x.org/a.rb"]) func refusesOddNames(_ name: String) {
        #expect(Change(.install, [package("iina"), package(name)]).arguments == nil)
    }
    @Test func refusesAMix() {
        #expect(Change(.update, []).arguments == nil)
        #expect(Change(.update, [package("a"), package("b", .tool)]).arguments == nil)
    }
    @Test func runsHomebrewWithACleanEnvironment() async throws {
        let nest = try Nest(), brew = try brew(nest, "env > env; cat > stdin; echo '==> Installing Cask iina'")
        setenv("DYLD_CROW_TEST", "x", 1)
        try await brew.run(Change(.install, [package("iina")])) { _ in }
        let env = try String(contentsOf: nest.dir.appending(path: "env"), encoding: .utf8)
        #expect(calls(nest) == ["install --cask -- iina"])
        for line in ["HOMEBREW_NO_ASK=1", "HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_AUTO_UPDATE=1", "SUDO_ASKPASS=/Applications/Crow.app/Contents/MacOS/Crow", "HOMEBREW_CROW_ASKS=iina", "PATH=/usr/bin:/bin:/usr/sbin:/sbin"] { #expect(env.contains(line + "\n")) }
        #expect(!env.contains("DYLD_CROW_TEST"))
        #expect(nest.exists(nest.dir.appending(path: "stdin")), "nothing to type into, so it can’t wait for an answer")
    }
    @Test func saysWhyItFailed() async throws {
        func problem(_ script: String) async throws -> String {
            let nest = try Nest(), brew = try brew(nest, script)
            do { try await brew.run(Change(.install, [package("iina")])) { _ in }; return "none" } catch { return error.localizedDescription }
        }
        #expect(try await problem("echo '==> Downloading'; echo 'Warning: x' >&2; echo \"Error: It seems there is already an App at '/Applications/IINA.app'.\" >&2; exit 1") == "It seems there is already an App at '/Applications/IINA.app'.")
        #expect(try await problem("echo 'sudo: no password was provided' >&2; echo 'Error: Failure while executing; `/usr/bin/sudo` exited with 1.' >&2; exit 1").contains("your password"))
        #expect(try await problem("echo 'Error: Cannot upgrade IINA because your terminal does not have App Management permissions' >&2; exit 1").contains("Full Disk Access"))
        #expect(try await problem("exit 3").contains("3"))
        #expect(try await problem("echo 'Error: Failure while executing; `/usr/bin/env ruby` exited with 1.'; echo 'Error: iina: Download failed for iina.'; exit 1") == "Download failed for iina.", "the last one is for people")
        #expect(try await problem("echo 'Error: It seems the existing App is different from the one being installed.'; exit 1").contains("Trash"), "says what to do about it")
    }

    // MARK: Progress

    @Test func followsTheDownload() {
        var screen = Screen()
        #expect(screen.read(Data("==> Fetching downloads for: iina\r\n".utf8)) == .downloading(nil))
        #expect(screen.read(Data("\u{1B}[?2026h⠞ Cask iina (1.5.2)      ###       Downloading  25.0MB/100.0MB\u{1B}[K\u{1B}[0G".utf8)) == .downloading(0.25))
        // a frame can arrive in two pieces, cut in the middle of a letter
        let frame = Data("⠦ Cask iina (1.5.2) #### Downloading 512.0KB/100.0MB\u{1B}[K\r⠦ Formula jq (1.8) # Downloading 100.0MB/100.0MB\r".utf8)
        _ = screen.read(frame.prefix(2))
        let step = screen.read(frame.dropFirst(2))
        guard case .downloading(let part?) = step else { Issue.record("no progress in \(String(describing: step))"); return }
        #expect(abs(part - 0.5025) < 0.001)
    }
    @Test(arguments: ["Installing Cask iina", "Moving App 'IINA.app' to '/Applications/IINA.app'", "Upgrading iina", "Uninstalling Cask iina", "Pouring jq--1.8.bottle.tar.gz", "Running installer for x with `sudo`", "Something new"])
    func noticesWhenStoppingWouldBreakThings(_ line: String) {
        var screen = Screen()
        #expect(screen.read(Data("==> Trusted cask a/b/iina\n==> Upgrading 3 outdated packages:\n==> Fetching downloads for: iina\n==> Downloading https://x.org/a\n".utf8)) == .downloading(nil))
        #expect(screen.read(Data("==> \(line)\n".utf8)) == .changing)
        #expect(screen.read(Data("Cask b (1) # Downloading 1.0MB/2.0MB\r".utf8)) == .changing, "there’s no way back")
    }
    @Test func cannotStopWhileAToolIsBeingRemoved() {
        var screen = Screen()   // for tools, Homebrew leaves the arrow out
        #expect(screen.read(Data("Uninstalling /opt/homebrew/Cellar/llvm/21.1... (9,000 files, 2GB)\n".utf8)) == .changing)
    }
    @Test func knowsWhichAppsAreOpen() throws {
        let json = String(decoding: Self.installed, as: UTF8.self).replacing(#"{"binary":["/x/agy"],"target":"/opt/homebrew/bin/agy"}"#, with: #"{"suite":["KiCad"],"target":"/Applications/KiCad"}"#)
        let all = try Package.installed(from: Data(json.utf8)), desk = all[0], suite = all[1]
        // macOS puts a slash behind the address of an open app, and that must not matter
        let open = Set([URL(filePath: "/Applications/AnyDesk.app", directoryHint: .isDirectory), URL(filePath: "/Applications/KiCad/KiCad.app", directoryHint: .isDirectory)].map(\.path))
        #expect(desk.isOpen(open) && suite.isOpen(open), "some come as a folder full of apps")
        #expect(!desk.isOpen(["/Applications/AnyDesk.app/Contents/Library/LoginItems/Helper.app", "/Applications/AnyDesk.app.old"]) && !suite.isOpen(["/Applications/KiCad 2/x.app"]) && !all[2].isOpen(open))
    }
    @Test func noticesWhenAnAppIsGone() throws {
        let nest = try Nest(); var app = package("x")
        #expect(!app.isBroken, "it never had an app")
        app.app = nest.dir.appending(path: "X.app"); #expect(app.isBroken)
        try FileManager.default.createDirectory(at: app.app!, withIntermediateDirectories: true); #expect(app.isBroken, "an update that was cut off leaves an empty folder")
        try nest.file("X.app/Contents/x", "x"); #expect(!app.isBroken)
    }

    // MARK: One after the other

    @MainActor private func brewery(_ nest: Nest, _ script: String) throws -> Brewery {
        let brew = try brew(nest, script)
        return Brewery(find: { brew }, catalogue: Catalogue(file: nest.dir.appending(path: "none")) { _ in throw URLError(.notConnectedToInternet) })
    }
    @MainActor @Test func doesOneThingAtATimeAndChecksWhatArrived() async throws {
        let nest = try Nest(), arrived = Box<[URL]>([])
        // updating changes what's installed, like the real one
        let brewery = try brewery(nest, "[ -e busy ] && echo overlap >> calls; touch busy; sleep 0.2; [ $1 = upgrade ] && sed -i '' -e 's/9\\.8\\.1/9.8.2/' -e 's/3\\.6\\.5/3.6.6/' -e 's/1\\.0\\.7,/1.0.8,/' installed.json; rm busy")
        brewery.onArrival = { arrived.value += $0 }
        await brewery.reload()
        let desk = try #require(brewery.installed?.first)
        brewery.add(Change(.update, [desk])); brewery.add(Change(.update, [desk])); brewery.add(Change(.install, [package("iina")]))
        #expect(brewery.queue.count == 2, "asking twice changes nothing")
        #expect(brewery.isBusy(desk) && brewery.isBusy(package("iina")) && !brewery.isBusy(package("zen")))
        await brewery.job?.value
        #expect(calls(nest).filter { !$0.hasPrefix("info") } == ["upgrade --cask -- anydesk", "install --cask -- iina"])
        #expect(brewery.queue.isEmpty && brewery.step == nil && brewery.installed?.first?.installed == "9.8.2")
        #expect(arrived.value == [URL(filePath: "/Applications/AnyDesk.app"), nest.dir.appending(path: "Caskroom/anydesk"), nest.dir.appending(path: "Caskroom/agy"), nest.dir.appending(path: "Cellar/openssl@3/3.6.6")], "everything new gets scanned, also what came along")
    }
    @MainActor @Test func carriesOnAfterAProblem() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "[ $4 = bad ] && { echo 'Error: No.' >&2; exit 1; }; exit 0")
        let problems = Box<[String]>([]); brewery.onProblem = { problems.value.append($0) }
        brewery.add(Change(.install, [package("bad")])); brewery.add(Change(.install, [package("good")]))
        await brewery.job?.value
        #expect(problems.value == ["bad: No."] && calls(nest).contains("install --cask -- good"))
    }
    @MainActor @Test func stopsADownloadButNotAChange() async throws {
        let nest = try Nest()
        let brewery = try brewery(nest, #"trap 'echo stopped >> calls; exit 130' INT; case $4 in slow) echo '==> Fetching downloads for: slow'; i=0; while [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done;; *) echo '==> Installing Cask x'; sleep 0.6;; esac; echo finished >> calls"#)
        let problems = Box<[String]>([]); brewery.onProblem = { problems.value.append($0) }
        brewery.add(Change(.install, [package("slow")]))
        while brewery.step != .downloading(nil) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(brewery.canStop); brewery.stop()
        await brewery.job?.value
        #expect(calls(nest).contains("stopped") && !calls(nest).contains("finished") && problems.value.isEmpty)

        brewery.add(Change(.install, [package("x")])); brewery.add(Change(.install, [package("later")]))
        while brewery.step != .changing { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!brewery.canStop); brewery.stop()
        brewery.drop(brewery.queue[1])
        await brewery.job?.value
        #expect(calls(nest).last { !$0.hasPrefix("info") } == "finished" && !calls(nest).contains { $0.hasSuffix("later") })
    }
    @MainActor @Test func updatesEverythingItSafelyCan() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "exit 0"), desk = nest.dir.appending(path: "AnyDesk.app")
        try nest.file("AnyDesk.app/Contents/x", "x"); try nest.file("installed.json", String(decoding: Self.installed, as: UTF8.self).replacing("/Applications/AnyDesk.app", with: desk.path))
        await brewery.reload()
        #expect(brewery.updates.map(\.token) == ["anydesk", "openssl@3", "0xMassi/webclaw/webclaw"])
        brewery.updateAll(except: [])
        #expect(brewery.queue == [Change(.update, [brewery.installed![2]]), Change(.update, [brewery.installed![0]])], "tools together, apps one by one, nothing from strangers")
        await brewery.job?.value
        brewery.updateAll(except: [desk.path])
        #expect(brewery.queue.map(\.packages.first?.token) == ["openssl@3"], "open apps are left alone")
        await brewery.job?.value
        try FileManager.default.removeItem(at: desk); brewery.updateAll(except: [])
        #expect(brewery.queue.map(\.packages.first?.token) == ["openssl@3"], "someone deleted it, so don’t bring it back")
        await brewery.job?.value
    }
    @MainActor @Test func finishesWhatItStartedBeforeCrowQuits() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "echo '==> Installing Cask x'; sleep 0.6; echo finished >> calls")
        brewery.add(Change(.install, [package("x")])); brewery.add(Change(.install, [package("later")]))
        while brewery.step != .changing { try await Task.sleep(for: .milliseconds(20)) }
        await brewery.finishUp()
        #expect(calls(nest).last { !$0.hasPrefix("info") } == "finished" && !calls(nest).contains { $0.hasSuffix("later") } && brewery.queue.isEmpty)
    }
    @MainActor @Test func neverUpdatesHomebrewDuringAChange() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "[ -e busy ] && echo overlap >> calls; touch busy; sleep 0.3; rm busy")
        async let one: Void = brewery.refresh(); async let two: Void = brewery.refresh(force: true)
        while !calls(nest).contains("update") { try await Task.sleep(for: .milliseconds(20)) }
        brewery.add(Change(.install, [package("x")]))
        _ = await (one, two); await brewery.job?.value
        #expect(calls(nest).filter { !$0.hasPrefix("info") } == ["update", "install --cask -- x"])
    }
    @MainActor @Test func checksWhatWasAskedForEvenIfItsVersionLooksTheSame() async throws {
        let nest = try Nest(), arrived = Box<[URL]>([]), brewery = try brewery(nest, "exit 0"); brewery.onArrival = { arrived.value += $0 }
        await brewery.reload(); brewery.add(Change(.update, [brewery.installed![1]])); await brewery.job?.value
        #expect(arrived.value == [nest.dir.appending(path: "Caskroom/agy")])
    }
    @MainActor @Test func stopsBeforeItHasEvenStarted() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "[ $1 = update ] && sleep 1; exit 0")
        async let look: Void = brewery.refresh()
        while !calls(nest).contains("update") { try await Task.sleep(for: .milliseconds(20)) }
        brewery.add(Change(.install, [package("x")])); brewery.add(Change(.install, [package("y")]))
        #expect(brewery.canStop); brewery.stop()
        #expect(brewery.queue.map(\.packages[0].token) == ["y"], "only what’s next")
        await look; await brewery.job?.value
        #expect(calls(nest).filter { !$0.hasPrefix("info") } == ["update", "install --cask -- y"])
    }
    @MainActor @Test func quitsAtOnceWhileOnlyLooking() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "[ $1 = update ] && sleep 2; exit 0")
        async let look: Void = brewery.refresh()
        while !calls(nest).contains("update") { try await Task.sleep(for: .milliseconds(20)) }
        brewery.add(Change(.install, [package("x")]))
        let took = await ContinuousClock().measure { await brewery.finishUp() }
        #expect(took < .seconds(1))
        await look; await brewery.job?.value
        #expect(!calls(nest).contains { $0.hasPrefix("install") })
    }
    @MainActor @Test func triesAgainWhenItCouldNotLook() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "[ -e online ] || { sed -i '' 's/9.8.2/9.9/' installed.json; exit 1; }")
        await brewery.refresh()
        #expect(brewery.isOutOfTouch && brewery.installed?.first?.version == "9.9", "a dead source can fail after the rest arrived")
        try nest.file("online", ""); await brewery.refresh(); #expect(!brewery.isOutOfTouch)
        await brewery.refresh()
        #expect(calls(nest).filter { $0 == "update" }.count == 2, "once an hour is enough when it works")
    }
    @MainActor @Test func loadsTheCatalogueOnce() async throws {
        let nest = try Nest(), asked = OSAllocatedUnfairLock(initialState: 0), online = OSAllocatedUnfairLock(initialState: false)
        let brewery = Brewery(find: { nil }, catalogue: Catalogue(file: nest.dir.appending(path: "c")) { url in
            asked.withLock { $0 += 1 }; try await Task.sleep(for: .milliseconds(200))
            guard online.withLock({ $0 }) else { throw URLError(.notConnectedToInternet) }
            return url.path.contains("analytics") ? (url.path.contains("cask") ? Self.counts : Self.toolCounts) : url.path.contains("cask") ? Self.casks : Self.tools
        })
        await brewery.loadCatalogue(); #expect(brewery.catalogueProblem != nil)
        online.withLock { $0 = true }; asked.withLock { $0 = 0 }
        // every letter someone types asks for it again
        async let a: Void = brewery.loadCatalogue(); async let b: Void = brewery.loadCatalogue(); async let c: Void = brewery.loadCatalogue()
        _ = await (a, b, c)
        #expect(asked.withLock { $0 } == 4 && brewery.catalogue.count == 4 && brewery.catalogueProblem == nil)
    }
    @MainActor @Test func managesWithoutHomebrew() async {
        let brewery = Brewery(find: { nil }, catalogue: Catalogue(file: URL(filePath: "/nowhere/x")) { _ in throw URLError(.notConnectedToInternet) })
        await brewery.reload()
        brewery.add(Change(.install, [package("iina")])); await brewery.job?.value
        #expect(brewery.isMissing && brewery.installed == nil && brewery.queue.isEmpty)
    }
}

/// Somewhere to write things down from a closure.
private final class Box<T>: @unchecked Sendable { var value: T; init(_ value: T) { self.value = value } }
