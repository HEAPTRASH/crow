import Foundation
import os
import Testing
@testable import CrowCore

struct BrewTests {
    static let installed = Data(#"""
    {"formulae":[
      {"name":"openssl@3","full_name":"openssl@3","tap":"homebrew/core","desc":"Cryptography toolkit","homepage":"https://openssl-library.org","versions":{"stable":"3.6.6"},"installed":[{"version":"3.6.5","installed_on_request":false,"runtime_dependencies":[]}],"pinned":false,"outdated":true,"disabled":false},
      {"name":"wireshark","full_name":"wireshark","tap":"homebrew/core","desc":null,"homepage":"javascript:alert(1)","versions":{"stable":"4.6"},"installed":[{"version":"4.6","installed_on_request":true,"runtime_dependencies":[{"full_name":"openssl@3"}]}],"pinned":true,"outdated":true,"disabled":false},
      {"name":"clawdia","full_name":"SomeOne/clawdia/clawdia","tap":"someone/clawdia","desc":"Not from Homebrew","homepage":"https://example.com","versions":{"stable":"2"},"installed":[{"version":"1","installed_on_request":true,"runtime_dependencies":null}],"pinned":false,"outdated":true,"disabled":false}],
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
    func brew(_ nest: Nest, _ script: String) throws -> Brew {
        try nest.file("installed.json", String(decoding: Self.installed, as: UTF8.self))
        let program = try nest.file("bin/brew", "#!/bin/sh\ncd '\(nest.dir.path)'\necho \"$@\" >> calls\n[ \"$1\" = info ] && { cat installed.json; exit 0; }\n\(script)\n", mode: 0o755)
        return Brew(program: program, helper: URL(filePath: "/Applications/Crow.app/Contents/MacOS/Crow"))
    }
    func calls(_ nest: Nest) -> [String] { ((try? String(contentsOf: nest.dir.appending(path: "calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    func package(_ token: String, _ kind: Package.Kind = .app) -> Package { Package(kind: kind, token: token, name: token) }

    // MARK: Reading

    @Test func readsWhatIsInstalled() throws {
        let all = try Package.installed(from: Self.installed)
        #expect(all.map(\.id) == ["app/anydesk", "app/agy", "tool/openssl@3", "tool/wireshark", "tool/someone/clawdia/clawdia"], "Homebrew itself isn’t sure how to write that last one")
        let desk = all[0], agy = all[1], ssl = all[2], shark = all[3], claw = all[4]
        #expect(desk.name == "AnyDesk" && desk.installed == "9.8.1" && desk.version == "9.8.2" && desk.canUpdate)
        #expect(desk.app == URL(filePath: "/Applications/AnyDesk.app") && desk.asksPassword)
        #expect(agy.name == "agy" && agy.installed == "1.0.7" && agy.version == "1.6.4" && agy.app == nil && !agy.asksPassword && !agy.canUpdate)
        #expect(!ssl.wasAskedFor && shark.wasAskedFor && shark.needs == ["openssl@3"])
        #expect(!shark.canUpdate, "kept at its version on purpose")
        #expect(shark.homepage == nil, "only web pages can be opened")
        #expect(claw.source == "SomeOne/clawdia" && ssl.source == nil)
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

    /// One app and one tool with everything Homebrew can say about them.
    static let details = #"""
    {"formulae":[
      {"full_name":"oldlib","desc":null,"versions":{"stable":"2"},"dependencies":["zlib"],"installed":[{"version":"1","time":1700000000,"runtime_dependencies":[{"full_name":"zlib"},{"full_name":"xz"}]}],"disabled":false,"deprecated":true,"deprecation_reason":"repo_archived","deprecation_date":"2026-01-01","disable_date":"2027-01-01",
       "caveats":"Put them in\n  $HOMEBREW_PREFIX/etc/oldlib\n"},
      {"full_name":"later","versions":{"stable":"2"},"dependencies":["zlib"],"installed":[],"disabled":false,"deprecated":false,"deprecation_date":"2030-01-01","deprecate_args":{"because":"unmaintained"},"caveats":null}],
     "casks":[
      {"full_token":"paint","name":["Paint"],"version":"3","installed":"3","installed_time":1700000001,"depends_on":{"macos":{">=":["13"]},"arch":[{"type":"arm","bits":64}],"formula":["ffmpeg"],"cask":["fonts"]},"caveats":"Open it once.\n","disabled":true,"deprecated":true,"disable_reason":"fails_gatekeeper_check","deprecation_reason":"unmaintained",
       "artifacts":[{"app":["Paint.app"],"target":"/Applications/Paint.app"},{"uninstall":[{"trash":"/not/this"}]},{"zap":[{"trash":["~/Library/Paint","~/Library/Paint*"],"rmdir":"~/Paint"},{"delete":"/Library/Paint"},{"launchctl":["a"],"trash":"~/.paint"}]},{"zap":[]}]},
      {"full_token":"odd","name":["Odd"],"version":"1","installed":null,"installed_time":null,"depends_on":{},"caveats":null,"disabled":false,"deprecated":true,"deprecation_reason":"requires a login to download","artifacts":[{"zap":[{"trash":"~/x"}]}]}]}
    """#
    @Test func readsTheDetails() throws {
        let all = try Package.installed(from: Data(Self.details.utf8)), paint = all[0], odd = all[1], lib = all[2], later = all[3]
        #expect(paint.arrived == Date(timeIntervalSince1970: 1_700_000_001) && lib.arrived == Date(timeIntervalSince1970: 1_700_000_000) && odd.arrived == nil)
        #expect(paint.note == "Open it once." && odd.note == nil && later.note == nil)
        #expect(lib.note?.hasPrefix("Put them in\n  /") == true && lib.note?.contains("HOMEBREW") == false, "a folder people can find")
        #expect(paint.needs == ["ffmpeg", "fonts"] && lib.needs == ["zlib", "xz"] && later.needs == ["zlib"])
        #expect(paint.belongings == ["~/Library/Paint", "~/Library/Paint*", "/Library/Paint", "~/.paint"], "only what a wipe adds, and a folder that only goes when it’s empty isn’t anything")
        #expect(odd.belongings.isEmpty, "nothing to wipe if it isn’t here")
    }
    @Test func saysWhyHomebrewStoppedOfferingSomething() throws {
        let all = try Package.installed(from: Data(Self.details.utf8)), paint = all[0], odd = all[1], lib = all[2], later = all[3]
        #expect(paint.isRetired && !paint.isRetiring && paint.reason == "It doesn’t pass Apple’s safety check.", "the newest reason counts")
        #expect(!lib.isRetired && lib.isRetiring && lib.reason == "Its makers closed the project.")
        #expect(odd.isRetiring && odd.reason == "Homebrew’s reason: requires a login to download.", "written to follow the word “because”")
        #expect(!later.isRetired && !later.isRetiring && later.reason == nil, "years away")
    }
    @Test func goesByWhatHomebrewWroteDownWhenTheAppArrived() async throws {
        let nest = try Nest(), brew = try brew(nest, "exit 0")
        try nest.file("installed.json", Self.details)
        var paint = try await brew.installed()[0]; #expect(paint.belongings.count == 4 && paint.wipeAsksPassword, "there’s no receipt")
        try nest.file("Caskroom/paint/.metadata/INSTALL_RECEIPT.json", #"{"time":1,"uninstall_artifacts":[{"app":["Paint.app"]},{"zap":[{"trash":["~/Library/Paint","~/Paint Pictures"]}]}]}"#)
        paint = try await brew.installed()[0]
        #expect(paint.belongings == ["~/Library/Paint", "~/Paint Pictures"] && !paint.wipeAsksPassword && !paint.asksPassword, "an uninstall uses the old list, not today’s")
        try nest.file("Caskroom/paint/.metadata/INSTALL_RECEIPT.json", #"{"uninstall_artifacts":[{"uninstall":[{"pkgutil":"org.paint"}]}]}"#); paint = try await brew.installed()[0]
        #expect(paint.belongings.isEmpty && paint.asksPassword, "nothing of its settings goes")
        for useless in [#"{"uninstall_artifacts":[]}"#, #"{"uninstall_artifacts":null}"#, "oops"] {
            try nest.file("Caskroom/paint/.metadata/INSTALL_RECEIPT.json", useless); #expect(try await brew.installed()[0].belongings.count == 4, "Homebrew falls back to the newest list too")
        }
    }
    @Test(arguments: [("delete", true), ("pkgutil", true), ("kext", true), ("trash", false), ("rmdir", false)]) func knowsWhenAWipeNeedsAnAdministrator(_ step: String, _ asks: Bool) throws {
        let app = try Package.installed(from: Data(#"{"formulae":[],"casks":[{"full_token":"a","name":["A"],"version":"1","installed":"1","artifacts":[{"zap":[{"\#(step)":["/Library/a"]}]}]}]}"#.utf8))[0]
        #expect(app.wipeAsksPassword == asks && !app.asksPassword)
    }
    @Test func fetchesTheCatalogueAgainWhenItsShapeChanged() async throws {
        let nest = try Nest(), asked = OSAllocatedUnfairLock(initialState: 0)
        let catalogue = Catalogue(file: nest.dir.appending(path: "c")) { url in
            asked.withLock { $0 += 1 }
            return url.path.contains("analytics") ? (url.path.contains("cask") ? Self.counts : Self.toolCounts) : url.path.contains("cask") ? Self.casks : Self.tools
        }
        _ = try await catalogue.load()
        // what Crow 0.3 kept
        let new = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: catalogue.file), format: nil) as? [[String: Any]])
        let old = new.map { $0.filter { ["kind", "token", "name", "about", "version", "homepage", "asksPassword", "updatesItself", "app", "isOutdated", "isPinned", "wasAskedFor", "needs", "popularity"].contains($0.key) } }
        try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0).write(to: catalogue.file)
        #expect(try await catalogue.load().count == 4 && asked.withLock { $0 } == 8)
    }

    // MARK: What’s on this Mac

    @Test func findsWhatAWipeWouldDelete() throws {
        let nest = try Nest(), home = nest.dir; var app = package("paint")
        for file in ["Library/Preferences/org.paint.plist", "Library/Preferences/org.paint.helper.plist", "Library/Preferences/org.painter.plist", "Library/Paint/a/b", ".paint/x", "Library/Caches/a.json", "Library/Caches/b.json", "elsewhere"] { try nest.file(file) }
        try FileManager.default.createSymbolicLink(at: home.appending(path: "Library/Link"), withDestinationURL: home.appending(path: "nowhere"))
        app.belongings = ["~/Library/Preferences/org.paint.*", "~/Library/Paint/a", "~/Library/Paint", "~/Library/Paint", "~/.paint/", "~/Library/Caches/{a,b}.json", "~/Library/Link", "~/gone", "~/gone*", home.path + "/elsewhere"]
        #expect(app.leftovers(home: home).map { String($0.path.dropFirst(home.path.count + 1)) }
            == [".paint", "Library/Caches/a.json", "Library/Caches/b.json", "Library/Link", "Library/Paint", "Library/Preferences/org.paint.helper.plist", "Library/Preferences/org.paint.plist", "elsewhere"], "each once, and nothing that’s inside another one")
    }
    @Test(arguments: ["/", "//", "/*/..", "~", "~/", "~//", "~/Library", "~/library/", "~//Library", "~/Librar*", "~/Library/.", "~/Library/../Library/Paint", "Library/Paint", "", "*", "$APPDIR/Paint", "~root", "../Library"]) func neverCountsTheWholeHomeAsLeftovers(_ path: String) throws {
        let nest = try Nest(); try nest.file("Library/Paint/x"); var app = package("paint")
        app.belongings = [path]; #expect(app.leftovers(home: nest.dir).isEmpty)
        app.belongings = [nest.dir.deletingLastPathComponent().path]; #expect(app.leftovers(home: nest.dir).isEmpty, "home is inside it")
    }

    @Test func givesUpOnLeftoversThatTakeForever() async throws {
        let nest = try Nest(), kept = try nest.file("kept/x", "hello"); var app = package("paint")
        app.belongings = [kept.path]; let quick = await app.remains()
        #expect(quick.files.map(\.path) == [kept.path] && quick.bytes ?? 0 > 0)
        app.belongings += ["/" + String(repeating: "{a,b}", count: 22)]   // some seconds, and twice as many with each pair
        let started = ContinuousClock.now, slow = await app.remains(within: .milliseconds(200))
        #expect(slow.files.isEmpty && ContinuousClock.now - started < .seconds(3), "or an odd app could never be uninstalled")
    }

    /// Puts an app on this made-up Mac.
    @discardableResult func put(_ nest: Nest, _ name: String, _ version: String, id: String? = nil) throws -> URL {
        try nest.file("\(name).app/Contents/Info.plist", "<plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>\(id ?? "org.\(name)")</string><key>CFBundleShortVersionString</key><string>\(version)</string></dict></plist>").deletingLastPathComponent().deletingLastPathComponent()
    }
    func offer(_ token: String, _ app: URL?, version: String = "1", updatesItself: Bool = false, popularity: Int = 0, ids: [String]? = nil) -> Package {
        var it = package(token); it.app = app.map { URL(filePath: $0.path) }; it.version = version; it.updatesItself = updatesItself; it.popularity = popularity
        it.ids = ids ?? app.map { ["org.\($0.deletingPathExtension().lastPathComponent.lowercased()).plist"] } ?? []; return it
    }
    @Test func findsAppsHomebrewCouldTakeOver() throws {
        let nest = try Nest(), dir = nest.dir
        let paint = try put(nest, "Paint", "1"), old = try put(nest, "Old", "0.9"), store = try put(nest, "Store", "1"), mine = try put(nest, "Mine", "1"), moved = try put(nest, "Moved", "1")
        try nest.file("Store.app/Contents/_MASReceipt/receipt"); try nest.file("Phone.app/Wrapper/x"); try nest.file("Suite/Paint.app/Contents/x")
        try FileManager.default.createDirectory(at: dir.appending(path: "Empty.app"), withIntermediateDirectories: true)
        var tool = Package(kind: .tool, token: "paint-tool", name: "paint-tool"); tool.app = paint; tool.version = "1"
        let all = [offer("paint@beta", paint, updatesItself: true, popularity: 900), offer("paint-fork", paint, popularity: 5), offer("paint", paint, popularity: 50), offer("wrong-paint", paint, version: "2", popularity: 9_000), tool,
                   offer("old", old), offer("old-but-fresh", old, updatesItself: true), offer("store", store, updatesItself: true), offer("mine", mine), offer("moved", moved),
                   offer("phone", dir.appending(path: "Phone.app"), updatesItself: true), offer("suite", dir.appending(path: "Suite"), updatesItself: true), offer("empty", dir.appending(path: "Empty.app"), updatesItself: true), offer("gone", dir.appending(path: "Gone.app"), updatesItself: true), offer("installer", nil, updatesItself: true)]
        let found = Package.adoptable(in: all, beside: [package("mine"), offer("moved-long-ago", moved)])
        #expect(found.map(\.token) == ["old-but-fresh", "paint"], "one for each app: the plain version, then the popular one")
        #expect(Package.adoptable(in: [all[0]], beside: []).map(\.token) == ["paint@beta"], "better than nothing")
    }
    @Test func neverMistakesAnotherMakersAppForItsOwn() throws {
        let nest = try Nest(), app = try put(nest, "Outline", "1.11", id: "com.wiki.Outline")
        let wiki = offer("wiki", app, version: "1.12", ids: ["com.wiki.outline.plist"]), notes = offer("notes", app, version: "6", updatesItself: true, popularity: 900, ids: ["org.notes.outline.plist", "com.wiki.outline2.plist"])
        #expect(Package.adoptable(in: [wiki, notes], beside: []).isEmpty, "Homebrew wouldn’t look, and the next update would bring the wrong one")
        #expect(notes.isDoubtful && !wiki.isDoubtful, "Homebrew compares the version itself if an app doesn’t update itself")
        try put(nest, "Outline", "1.12", id: "com.wiki.Outline"); #expect(Package.adoptable(in: [wiki, notes], beside: []).map(\.token) == ["wiki"])
        for id in ["org.notes.Outline", "org.Notes"] { try put(nest, "Outline", "2", id: id); #expect(Package.adoptable(in: [wiki, notes], beside: []).map(\.token) == ["notes"] && !notes.isDoubtful) }
        try put(nest, "Outline", "6", id: "outline"); #expect(notes.isDoubtful, "that could be anybody")
        try FileManager.default.removeItem(at: app); #expect(!notes.isDoubtful, "nothing in its way")
    }
    @Test func learnsTheIDsOfAppsThatUpdateThemselves() throws {
        let steps = #""artifacts":[{"uninstall":[{"quit":["org.fox","org.fox.helper"],"signal":[["TERM","x.y"]],"script":{"sudo":true}}]},{"zap":[{"trash":["~/Library/Caches/Org.Fox*","~/.fox"],"delete":"/Library/Preferences/org.fox.daemon.plist"}]},"#
        let all = try Package.catalogue(casks: Data(String(decoding: Self.casks, as: UTF8.self).replacing(#""artifacts":["#, with: steps, maxReplacements: 1).utf8), tools: Self.tools, counts: [Self.counts, Self.toolCounts])
        #expect(all[0].ids == ["org.fox", "org.fox.helper", "org.fox*", "org.fox.daemon.plist"] && all[0].belongings.isEmpty)
        #expect(all[1].ids.isEmpty, "Homebrew looks at the others itself")
    }
    @Test func looksThroughTheWholeCatalogueQuickly() throws {
        let nest = try Nest(), paint = try put(nest, "Paint", "1")
        let all = (0..<8_000).map { offer("app\($0)", nest.dir.appending(path: "App \($0).app")) } + [offer("paint", paint)]
        let took = ContinuousClock().measure { #expect(Package.adoptable(in: all, beside: []).map(\.token) == ["paint"]) }
        #expect(took < .seconds(1))
    }

    // MARK: Asking Homebrew

    @Test func asksForExactlyOneThing() {
        #expect(Change(.install, [package("iina")]).arguments == ["install", "--cask", "--", "iina"])
        #expect(Change(.adopt, [package("iina")]).arguments == ["install", "--cask", "--adopt", "--", "iina"])
        #expect(Change(.update, [package("jq", .tool), package("SomeOne/clawdia/clawdia", .tool)]).arguments == ["upgrade", "--formula", "--", "jq", "SomeOne/clawdia/clawdia"])
        #expect(Change(.uninstall, [package("openssl@3", .tool)]).arguments == ["uninstall", "--formula", "--force", "--", "openssl@3"], "every version of it")
        #expect(Change(.uninstall, [package("iina")]).arguments == ["uninstall", "--cask", "--", "iina"])
        #expect(Change(.repair, [package("iina")]).arguments == ["reinstall", "--cask", "--", "iina"])
        #expect(Change(.wipe, [package("iina")]).arguments == ["uninstall", "--cask", "--zap", "--", "iina"])
        #expect(Change(.wipe, [package("jq", .tool)]).arguments == nil, "tools leave nothing that Homebrew knows of")
        #expect(Change(.keep, [package("iina")]).arguments == ["pin", "--cask", "--", "iina"] && Change(.keep, [package("a/b/jq", .tool)]).arguments == ["pin", "--formula", "--", "a/b/jq"])
        #expect(Change(.release, [package("iina")]).arguments == ["unpin", "--cask", "--", "iina"] && Change(.release, [package("jq", .tool)]).arguments == ["unpin", "--formula", "--", "jq"])
        #expect(Change(.start, name: "beat").arguments == ["services", "restart", "beat"], "a plain start fails for one that stopped working")
        #expect(Change(.stop, name: "postgresql@17").arguments == ["services", "stop", "postgresql@17"])
        #expect(Change(.connect, name: "some-one/tap").arguments == ["tap", "some-one/tap"] && Change(.disconnect, name: "SomeOne/clawdia").arguments == ["untap", "SomeOne/clawdia"])
        #expect(Change(.tidy).arguments == ["cleanup", "--prune=all"])
    }
    @Test func finishesAnUninstallThatWasCutOff() throws {
        let nest = try Nest(), app = offer("paint", try put(nest, "Paint", "1"))
        #expect(Change(.wipe, [app]).arguments == ["uninstall", "--cask", "--zap", "--", "paint"])
        try FileManager.default.removeItem(at: app.app!)   // Homebrew kept a copy, and stumbles over it from then on
        #expect(Change(.wipe, [app]).arguments == ["uninstall", "--cask", "--force", "--zap", "--", "paint"] && Change(.uninstall, [app]).arguments == ["uninstall", "--cask", "--force", "--", "paint"])
        #expect(Change(.update, [app]).arguments == ["upgrade", "--cask", "--", "paint"])
    }
    @Test(arguments: ["--force", "../x", "a b", "", "a;b", "a/b", "/etc/x.rb", "a/../b", "x/y/z/w", "a\nb", "https://x.org/a.rb"]) func refusesOddNames(_ name: String) {
        #expect(Change(.install, [package("iina"), package(name)]).arguments == nil)
        #expect(!Change(.wipe, [package(name)]).isValid && !Change(.keep, [package(name)]).isValid && !Change(.start, name: name).isValid && !Change(.stop, name: name).isValid)
    }
    @Test(arguments: ["--force", "a", "a/b/c", "a/", "/b", "/a/b", "a//b", "a/..", "../b", "a/.b", "-a/b", "a/--force", "a b/c", "a/b ", " a/b", "a/b\n", "a/b\n--force", "~/b", "https://x.org/b", "https://github.com/a/b", "git@x.org:a/b", "a/b;c", "a/$b", "", "ä/b"]) func refusesOddSources(_ name: String) {
        #expect(!Change(.connect, name: name).isValid && !Change(.disconnect, name: name).isValid)
    }
    @Test func refusesAMix() {
        #expect(Change(.update, []).arguments == nil)
        #expect(Change(.update, [package("a"), package("b", .tool)]).arguments == nil)
        #expect(!Change(.start).isValid && !Change(.connect).isValid && !Change(.connect, [package("a")]).isValid && !Change(.install, name: "a").isValid)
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
    @Test func saysWhatWentWrongWithHousekeeping() async throws {
        func problem(_ change: Change, _ script: String) async throws -> String {
            let nest = try Nest(), brew = try brew(nest, script)
            do { try await brew.run(change) { _ in }; return "none" } catch { return error.localizedDescription }
        }
        // word for word what Homebrew 7 says
        let clone = "Error: Failure while executing; `/usr/bin/env git -c core.hooksPath=/dev/null clone https://github.com/some/homebrew-one /x` exited with 128. Here is the output:"
        #expect(try await problem(Change(.connect, name: "some/one"), "echo \"fatal: could not read Username for 'https://github.com': terminal prompts disabled\" >&2; echo '\(clone)' >&2; exit 1") == "GitHub has no source with that name.")
        #expect(try await problem(Change(.connect, name: "some/one"), "echo \"remote: Repository not found.\" >&2; echo \"fatal: repository 'https://github.com/some/homebrew-one/' not found\" >&2; echo '\(clone)' >&2; exit 1") == "GitHub has no source with that name.", "that’s how it sounds once someone signed in to GitHub")
        let kept = "echo '==> Zapping Cask iina'; echo 'Warning: The following files could not be trashed, please do so manually:' >&2; echo '\(NSHomeDirectory())/Library/Containers/iina' >&2; echo '/Library/Some Thing' >&2; echo '==> Removing all staged versions' ; echo /not/this; exit 0"
        #expect(try await problem(Change(.wipe, [package("iina")]), kept) == "The app is gone, but macOS kept some of its files. You can drag them to the Trash in Finder: ~/Library/Containers/iina and /Library/Some Thing", "Homebrew itself calls that a success")
        #expect(try await problem(Change(.wipe, [package("iina")]), "echo '==> Removing App'; echo 'sudo: no password was provided' >&2; exit 1") == "The app may be gone already, but some of its files need your password. Uninstall it again to delete them.")
        #expect(try await problem(Change(.update, [package("iina")]), kept) == "none", "the new version is there, so nothing’s missing")
        #expect(try await problem(Change(.start, name: "x"), "echo 'Error: No available formula with the name \"x\".' >&2; exit 1") == "No available formula with the name \"x\".")
        #expect(try await problem(Change(.disconnect, name: "some/one"), "echo 'Error: Refusing to untap some/one because it contains the following installed formulae:' >&2; echo some/one/x >&2; exit 1") == "Something from it is still on this Mac. Uninstall that first.")
        #expect(try await problem(Change(.connect, name: "--force"), "exit 0") == "Crow doesn’t trust that name.")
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

    @MainActor func brewery(_ nest: Nest, _ script: String) throws -> Brewery {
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
    @MainActor @Test func neverStopsHousekeepingHalfway() async throws {
        let nest = try Nest(), arrived = Box<[URL]>([])
        let brewery = try brewery(nest, #"trap 'echo stopped >> calls; exit 130' INT; echo '==> Downloading x'; echo 'Cask x (1) # Downloading 1.0MB/2.0MB'; sleep 0.4; echo finished >> calls"#)
        brewery.onArrival = { arrived.value += $0 }
        await brewery.reload(); let desk = brewery.installed![0], ssl = brewery.installed![2]
        for change in [Change(.keep, [desk]), Change(.release, [ssl]), Change(.start, name: "x"), Change(.connect, name: "a/b"), Change(.tidy)] {
            brewery.add(change); brewery.add(change)
            #expect(brewery.queue == [change], "asking twice changes nothing")
            while brewery.step == nil { try await Task.sleep(for: .milliseconds(5)) }
            while !brewery.queue.isEmpty { #expect(brewery.step == .changing && !brewery.canStop); brewery.stop(); try await Task.sleep(for: .milliseconds(20)) }
            await brewery.job?.value
        }
        #expect(calls(nest).filter { $0 == "finished" }.count == 5 && !calls(nest).contains("stopped"))
        #expect(arrived.value.isEmpty, "nothing new, so nothing to scan")
    }
    @MainActor @Test func keepsWaitingHousekeepingApart() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "sleep 0.2"), box = package("box", .tool)
        brewery.add(Change(.start, name: "box")); brewery.add(Change(.stop, name: "box")); brewery.add(Change(.tidy))
        brewery.add(Change(.connect, name: "Some/Tap")); brewery.add(Change(.disconnect, name: "some/tap")); brewery.add(Change(.keep, [box])); brewery.add(Change(.uninstall, [box]))
        #expect(brewery.queue.map(\.verb) == [.start, .tidy, .connect, .keep], "one thing at a time for each of them, however it’s spelled")
        #expect(brewery.isBusy(box) && brewery.isBusy(Change(.stop, name: "box")) && brewery.isBusy(Change(.disconnect, name: "SOME/tap")) && brewery.isBusy(Change(.tidy)))
        #expect(!brewery.isBusy(Change(.stop, name: "other")) && !brewery.isBusy(package("box")))
        brewery.drop(brewery.queue[2]); brewery.drop(Change(.tidy))
        await brewery.job?.value
        #expect(calls(nest).filter { !$0.hasPrefix("info") } == ["services restart box", "pin --formula -- box"])
    }
    @MainActor @Test func updatesEverythingItSafelyCan() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "exit 0"), desk = nest.dir.appending(path: "AnyDesk.app")
        try nest.file("AnyDesk.app/Contents/x", "x"); try nest.file("installed.json", String(decoding: Self.installed, as: UTF8.self).replacing("/Applications/AnyDesk.app", with: desk.path))
        await brewery.reload()
        #expect(brewery.updates.map(\.token) == ["anydesk", "openssl@3", "SomeOne/clawdia/clawdia"])
        #expect(brewery.ready(except: []).map(\.token) == ["anydesk", "openssl@3"] && brewery.ready(except: [desk.path]).map(\.token) == ["openssl@3"], "lets a button know if there’s anything to do")
        brewery.updateAll(except: [])
        #expect(brewery.ready(except: []).isEmpty, "all on their way")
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
    @MainActor @Test func keepsQuietWhenNobodyAskedForHomebrew() async throws {
        let nest = try Nest(), problems = Box<[String]>([]), brewery = try brewery(nest, "exit 0"); brewery.onProblem = { problems.value.append($0) }
        try nest.file("installed.json", "oops")
        await brewery.refresh(quietly: true); #expect(brewery.installed == nil && problems.value.isEmpty, "opening the menu is no reason to complain")
        await brewery.refresh(); #expect(problems.value.count == 1)
    }
    @MainActor @Test func triesAgainWhenItCouldNotLook() async throws {
        let nest = try Nest(), brewery = try brewery(nest, "[ -e online ] || { sed -i '' 's/9.8.2/9.9/' installed.json; exit 1; }")
        func looks() -> Int { calls(nest).filter { $0 == "update" }.count }
        await brewery.refresh()
        #expect(brewery.isOutOfTouch && brewery.installed?.first?.version == "9.9", "a dead source can fail after the rest arrived")
        await brewery.refresh(); await brewery.refresh(quietly: true); #expect(looks() == 1, "one dead source must not mean an update for every glance at the menu")
        brewery.lastTry -= 601; await brewery.refresh(quietly: true); #expect(looks() == 1, "the menu can wait for an hour")
        try nest.file("online", ""); await brewery.refresh(); #expect(looks() == 2 && !brewery.isOutOfTouch)
        brewery.lastTry -= 601; await brewery.refresh(); #expect(looks() == 2, "once an hour is enough when it works")
        brewery.lastTry -= 3_000; await brewery.refresh(quietly: true); #expect(looks() == 3)
        await brewery.refresh(force: true); #expect(looks() == 4)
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
        await c; #expect(brewery.catalogue.count == 4, "whoever asks gets it, also while it’s still on its way")
        _ = await (a, b); await brewery.loadCatalogue()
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
final class Box<T>: @unchecked Sendable { var value: T; init(_ value: T) { self.value = value } }
