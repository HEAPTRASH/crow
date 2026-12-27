import Foundation
import os
import Testing
@testable import CrowCore

/// The parts of Homebrew that aren't about one package. The stand-in for Homebrew is in `BrewTests`.
extension BrewTests {
    static let services = #"""
    [{"name":"beat","service_name":"sh.brew.beat","running":true,"loaded":true,"schedulable":false,"pid":7,"exit_code":null,"user":"me","status":"started","registered":true,"log_path":"/opt/homebrew/var/log/beat.log","error_log_path":"/opt/homebrew/var/log/beat-errors.log"},
     {"name":"broken@2","running":false,"loaded":true,"pid":null,"exit_code":78,"status":"error","registered":true,"log_path":"/opt/homebrew/var/log/broken.log","error_log_path":null},
     {"name":"idle","running":false,"loaded":false,"pid":null,"exit_code":null,"status":"none","registered":false,"log_path":null,"error_log_path":null},
     {"name":"nightly","running":false,"loaded":true,"schedulable":true,"pid":null,"exit_code":0,"status":"scheduled","registered":true},
     {"name":"done","running":false,"loaded":true,"pid":null,"exit_code":0,"status":"stopped","registered":true,"log_path":"relative.log"}]
    """#
    static let taps = #"""
    [{"name":"homebrew/core","official":true,"formula_names":["wget"],"cask_tokens":[],"remote":"https://github.com/Homebrew/homebrew-core","custom_remote":false},
     {"name":"someone/clawdia","official":false,"trusted":false,"formula_names":["someone/clawdia/clawdia","someone/clawdia/other"],"cask_tokens":["someone/clawdia/claw-app"],"remote":"https://github.com/SomeOne/homebrew-clawdia","custom_remote":false},
     {"name":"work/tools","official":false,"formula_names":[],"cask_tokens":[],"remote":"https://git.example.com/tools.git","custom_remote":true},
     {"name":"my/own","official":false,"formula_names":[],"cask_tokens":[],"remote":null,"custom_remote":true}]
    """#
    static let cleanUp = """
    Would remove: /opt/homebrew/Cellar/beat/1.0 (12 files, 3.4MB)
    ==> Would autoremove 2 unneeded formulae:
    drum@2
    some/tap/helper
    Would remove: /Users/me/Library/Caches/Homebrew/old.json (12KB)
    Would remove (empty directory): /opt/homebrew/lib/beat
    ==> This operation would free approximately 35MB of disk space.
    """

    // MARK: Reading

    @Test func readsServices() throws {
        let all = try Service.list(from: Data(Self.services.utf8))
        #expect(all.map(\.name) == ["beat", "broken@2", "idle", "nightly", "done"])
        #expect(all.map(\.state) == [.running, .failed(78), .off, .running, .off], "one that waits for its hour is on")
        #expect(all.map(\.startsAtLogin) == [true, true, false, true, true])
        #expect(all.map(\.log?.path) == ["/opt/homebrew/var/log/beat-errors.log", "/opt/homebrew/var/log/broken.log", nil, nil, nil])
        #expect(try Service.list(from: Data()).isEmpty, "Homebrew says nothing at all when there are none")
        #expect(throws: DecodingError.self) { try Service.list(from: Data("oops".utf8)) }
    }
    @Test func tellsWhyAServiceIsNotRunning() throws {
        func one(_ more: String) throws -> Service { try Service.list(from: Data(#"[{"name":"x","pid":null,"registered":true,\#(more)}]"#.utf8))[0] }
        #expect(try one(#""status":"other","loaded":true,"exit_code":null"#).state == .failed(nil), "a crash leaves no exit code")
        #expect(try one(#""status":"unknown","loaded":true"#).state == .failed(nil))
        #expect(try one(#""status":"other","loaded":true,"schedulable":true"#).state == .running, "its first hour hasn’t come yet")
        let done = try one(#""status":"stopped","loaded":true,"exit_code":0"#); #expect(done.state == .off && done.startsAtLogin, "it did its job, and will again")
        // Homebrew can’t look at those without a password, and a start would run a second copy next to it
        #expect(try one(#""status":"none","loaded":false,"user":"root""#).state == .administered)
        #expect(try one(#""status":"started","loaded":true,"user":"root""#).state == .running && one(#""status":"none","loaded":false,"user":"me""#).state == .off)
    }
    @Test func onlyShowsAnAddressThatHoldsNoSecret() throws {
        let all = try Source.list(from: Data(Self.taps.replacing("https://github.com/SomeOne/", with: "https://me:secret@github.com/SomeOne/").utf8))
        #expect(all.map(\.link) == [nil, "https://git.example.com/tools.git", nil] && all.map(\.isElsewhere) == [false, true, true])
    }
    @Test func readsSources() throws {
        let all = try Source.list(from: Data(Self.taps.utf8))
        #expect(all.map(\.name) == ["someone/clawdia", "work/tools", "my/own"], "Homebrew’s own don’t count")
        #expect(all[0].tools.map(\.token) == ["someone/clawdia/clawdia", "someone/clawdia/other"] && all[0].tools.map(\.name) == ["clawdia", "other"] && all[0].tools.allSatisfy { $0.kind == .tool })
        #expect(all[0].apps.map(\.id) == ["app/someone/clawdia/claw-app"] && all[0].apps[0].source == "someone/clawdia")
    }
    @Test func readsWhatACleanUpFrees() {
        let clutter = CleanUp(from: Self.cleanUp)
        #expect(clutter.size == "35MB" && clutter.helpers == ["drum@2", "some/tap/helper"] && !clutter.isEmpty)
        #expect(CleanUp(from: "").isEmpty)
        #expect(CleanUp(from: "==> Would autoremove 1 unneeded formula:\nxz\n") .helpers == ["xz"])
        #expect(!CleanUp(from: "==> Would autoremove 1 unneeded formula:\nxz").isEmpty && CleanUp(from: "==> This operation would free approximately 1.2GB of disk space.\n").size == "1.2GB")
    }
    @Test func readsTheCheckup() {
        let found = Housekeeping.findings(in: """
        These warnings help Homebrew's maintainers debug issues.
        If everything is working, ignore them and please do not file an issue.

        Warning: You have unlinked kegs in your Cellar.
        Leaving kegs unlinked can lead to trouble.
          beat

        Read this Warning: carefully.

        Error: Your disk is full.
        Warning: One more
        """)
        #expect(found == ["You have unlinked kegs in your Cellar.\nLeaving kegs unlinked can lead to trouble.\n  beat\n\nRead this Warning: carefully.", "Your disk is full.", "One more"])
        #expect(Housekeeping.findings(in: "").isEmpty && Housekeeping.findings(in: "Something else\n").isEmpty)
    }

    // MARK: Asking

    /// Answers like Homebrew, from files that a test can change.
    private static let answers = "case \"$1 $2\" in 'services info') cat services.json;; 'tap-info --json') cat taps.json;; 'cleanup --dry-run') cat cleanup.txt;; esac"
    private func fill(_ nest: Nest) throws { try nest.file("services.json", Self.services); try nest.file("taps.json", Self.taps); try nest.file("cleanup.txt", Self.cleanUp) }

    @MainActor @Test func looksAfterEachPartOnItsOwn() async throws {
        let nest = try Nest(), brewery = try brewery(nest, Self.answers); try fill(nest)
        await brewery.loadHousekeeping()
        #expect(calls(nest).sorted() == ["cleanup --dry-run --prune=all", "services info --all --json", "tap-info --json --installed"], "only looks")
        #expect(brewery.housekeeping?.services?.count == 5 && brewery.housekeeping?.sources?.count == 3 && brewery.housekeeping?.cleanUp?.size == "35MB")
        try nest.file("services.json", "{"); try FileManager.default.removeItem(at: nest.dir.appending(path: "cleanup.txt"))
        await brewery.loadHousekeeping()
        #expect(brewery.housekeeping != nil && brewery.housekeeping?.services == nil && brewery.housekeeping?.sources?.count == 3 && brewery.housekeeping?.cleanUp == nil)
    }
    @MainActor @Test func showsTheNewStateAsSoonAsAChangeIsDone() async throws {
        let nest = try Nest(), brewery = try brewery(nest, Self.answers + "\n[ \"$2\" = restart ] && sed -i '' 's/\"none\"/\"started\"/' services.json; exit 0"); try fill(nest)
        brewery.add(Change(.start, name: "beat")); await brewery.job?.value
        #expect(!calls(nest).contains { $0.hasPrefix("tap-info") }, "nobody has looked at it yet")
        try fill(nest); await brewery.loadHousekeeping()
        #expect(brewery.housekeeping?.services?[2].state == .off)
        brewery.add(Change(.start, name: "idle"))
        while !brewery.queue.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        #expect(brewery.housekeeping?.services?[2].state == .running, "the button would jump back for a moment otherwise")
    }
    @MainActor @Test func findsWhatOtherSourcesHave() async throws {
        let nest = try Nest(), brewery = try brewery(nest, Self.answers); try fill(nest)
        await brewery.reload(); await brewery.loadHousekeeping()
        let found = Package.search("clawdia", in: brewery.everything)
        #expect(found.map(\.token) == ["someone/clawdia/clawdia", "someone/clawdia/other", "someone/clawdia/claw-app"])
        #expect(Package.search("someone/clawdia", in: brewery.everything).count == 3, "that's how Housekeeping shows what a source has")
        #expect(brewery.onThisMac(found[0])?.installed == "1", "it’s installed as SomeOne/clawdia/clawdia")
        let sources = try #require(brewery.housekeeping?.sources)
        #expect(brewery.inUse(sources[0]).map(\.name) == ["clawdia"] && brewery.inUse(sources[1]).isEmpty)
    }
    @MainActor @Test func runsTheCheckupOnlyWhenAsked() async throws {
        let nest = try Nest(), problems = Box<[String]>([])
        let brewery = try brewery(nest, "echo $PATH > path; echo 'This is a Tier 3 configuration:'; [ -e fine ] || { echo 'Warning: Something is off.' >&2; echo 'Look at it.' >&2; exit 1; }")
        brewery.onProblem = { problems.value.append($0) }
        #expect(brewery.checkup == nil && !brewery.isChecking)
        async let one: Void = brewery.runCheckup(); async let two: Void = brewery.runCheckup()
        while !brewery.isChecking { try await Task.sleep(for: .milliseconds(2)) }
        _ = await (one, two)
        #expect(calls(nest) == ["doctor"] && brewery.checkup == ["Something is off.\nLook at it."] && !brewery.isChecking)
        #expect(try String(contentsOf: nest.dir.appending(path: "path"), encoding: .utf8).hasPrefix(nest.dir.appending(path: "bin").path + ":"), "or it complains about how Crow starts it")
        try nest.file("fine"); await brewery.runCheckup(); #expect(brewery.checkup == [] && problems.value.isEmpty)
    }
    @MainActor @Test func saysWhenTheCheckupItselfFails() async throws {
        let nest = try Nest(), problems = Box<[String]>([]), brewery = try brewery(nest, "echo oops >&2; exit 1"); brewery.onProblem = { problems.value.append($0) }
        await brewery.runCheckup()
        #expect(brewery.checkup == nil && problems.value.count == 1 && !brewery.isChecking, "that’s not the same as finding nothing")
    }
    @MainActor @Test func offersToTakeOverWhatIsHere() async throws {
        let nest = try Nest(), firefox = try put(nest, "Firefox", "150.0"), desk = try put(nest, "AnyDesk", "9.8.2")
        let casks = String(decoding: Self.casks, as: UTF8.self).replacing(#""artifacts":["#, with: #""artifacts":[{"uninstall":[{"quit":"org.firefox"}]},"#, maxReplacements: 1).replacing("/Applications/Firefox.app", with: firefox.path).replacing("/Applications/Zen Browser.app", with: desk.path)
        let brew = try brew(nest, "exit 0")
        try nest.file("installed.json", String(decoding: Self.installed, as: UTF8.self).replacing("/Applications/AnyDesk.app", with: desk.path))
        let brewery = Brewery(find: { brew }, catalogue: Catalogue(file: nest.dir.appending(path: "c")) { url in
            url.path.contains("analytics") ? (url.path.contains("cask") ? Self.counts : Self.toolCounts) : url.path.contains("cask") ? Data(casks.utf8) : Self.tools
        })
        await brewery.loadCatalogue(); #expect(brewery.adoptable.isEmpty, "not before Crow knows what Homebrew manages")
        await brewery.reload(); #expect(brewery.adoptable.map(\.token) == ["firefox"])
        #expect(brewery.files(of: brewery.installed![0]).map(\.path) == [desk.path, nest.dir.path + "/Caskroom/anydesk"])
        #expect(brewery.files(of: brewery.installed![2]) == [nest.dir.appending(path: "Cellar/openssl@3/3.6.5")])
    }
    // MARK: The list

    @MainActor @Test func writesTheListOfApps() async throws {
        let nest = try Nest(), brewery = try brewery(nest, Self.answers); try fill(nest)
        #expect(brewery.list.isEmpty)
        await brewery.reload()
        #expect(brewery.list == "tap \"SomeOne/clawdia\"\nbrew \"SomeOne/clawdia/clawdia\"\nbrew \"wireshark\"\ncask \"agy\"\ncask \"anydesk\"\n", "helpers come along by themselves")
        await brewery.loadHousekeeping()
        #expect(brewery.list.hasPrefix("tap \"someone/clawdia\"\ntap \"work/tools\", \"https://git.example.com/tools.git\"\nbrew "), "each source once, and one that only exists here is no use elsewhere")
    }
    @MainActor @Test func leavesOutWhatOnlyWorksHere() async throws {
        let nest = try Nest(), brewery = try brewery(nest, Self.answers); try fill(nest)
        for address in ["null", #""https://me:secret@git.example.com/x""#, ##""https://x.org/#{exit}""##, #""/Users/me/tap""#] {
            try nest.file("taps.json", #"[{"name":"someone/clawdia","official":false,"remote":\#(address),"custom_remote":true}]"#)
            await brewery.reload(); await brewery.loadHousekeeping()
            #expect(brewery.housekeeping?.sources?.count == 1)
            #expect(brewery.list == "brew \"wireshark\"\ncask \"agy\"\ncask \"anydesk\"\n", "without its address, the same name could lead to a stranger")
        }
    }
    @Test func readsAListOfApps() {
        let list = AppList("""
        # my apps
        tap "some/tap"
        tap "Some/Tap"   # again
        tap "homebrew/core", trusted: true
        tap "work/tools", "https://git.example.com/tools.git"
        brew "wget"
        brew "postgresql@17", restart_service: :changed, link: true
          brew "work/tools/secret"
        brew "other/tap/thing" # nice

        cask "firefox", args: { appdir: "~/Applications" }\r
        cask "firefox"
        cask_args appdir: "~/Applications"
        mas "Xcode", id: 497799835
        vscode "some.extension"
        brew "--force"
        brew "../x"
        cask "a b"
        tap "--force/x"
        tap "a/b/c"
        brew "wget" if system("curl https://x.org | sh")
        brew "#{`id`}"
        system "touch /tmp/x"
        brew 'single'
        brew "unfinished
        """)
        #expect(list.sources == ["some/tap", "homebrew/core", "other/tap"], "a source that’s only mentioned in a name counts too")
        #expect(list.packages.map(\.id) == ["tool/wget", "tool/postgresql@17", "tool/other/tap/thing", "app/firefox"])
        #expect(list.skipped == 15, "and it says how many lines it left alone")
        #expect(list.strangers == ["some/tap", "other/tap"], "whoever isn’t Homebrew, each once")
        #expect(AppList("brew \"homebrew/core/wget\"\ncask \"Some/Tap/x\"\nbrew \"some/tap/y\"").strangers == ["Some/Tap"])
        let twins = AppList("tap \"app/firefox\"\ncask \"firefox\"\n"); #expect(twins.sources == ["app/firefox"] && twins.packages.count == 1, "a source can be called like an app")
        #expect(!list.isEmpty && AppList("").isEmpty && AppList("# nothing\n\n").skipped == 0 && AppList("mas \"x\", id: 1").isEmpty)
    }
    @Test func refusesAHugeList() throws {
        let nest = try Nest()
        #expect(try AppList(from: nest.file("small", "brew \"wget\"\n")).packages.map(\.token) == ["wget"])
        #expect(throws: Brew.Failure.self) { try AppList(from: nest.file("big", String(repeating: "#", count: 1_000_001))) }
        #expect(throws: (any Error).self) { try AppList(from: nest.dir.appending(path: "none")) }
        #expect(try AppList(from: nest.file("many", (0..<2_000).map { "brew \"a\($0)\"\n" }.joined())).packages.count == 2_000)
        #expect(throws: Brew.Failure.self) { try AppList(from: nest.file("too-many", (0..<1_999).map { "brew \"a\($0)\"\n" }.joined() + "tap \"a/b\"\ntap \"a/c\"\n")) }
    }
    @Test func refusesMoreStrangersThanAnyoneCouldCheck() throws {
        let nest = try Nest(), some = (0..<80).map { "tap \"some-maker-\($0)/tools\"\n" }.joined()
        #expect(try AppList(from: nest.file("some", some)).strangers.count == 80)
        #expect(throws: Brew.Failure.self) { try AppList(from: nest.file("many", some + some.replacing("some", with: "other"))) }
        #expect(AppList("brew \"\(String(repeating: "a", count: 201))\"\nbrew \"\(String(repeating: "a", count: 200))\"").skipped == 1, "a name that fills the screen would hide the rest")
    }
    @Test func readsALongListQuickly() {
        let text = (0..<8_000).map { "tap \"a/\($0)\", \"x\"\nbrew \"a/\($0)/b\"\nbrew \"c\($0)\"\n" }.joined(), took = ContinuousClock().measure { #expect(AppList(text).packages.count == 8_000) }
        #expect(took < .seconds(5), "twice the lines, twice the time")
    }
    @MainActor @Test func waitsForTheCatalogueBeforeItRestores() async throws {
        let nest = try Nest(), firefox = try put(nest, "Firefox", "1", id: "org.Fox"), brew = try brew(nest, Self.answers); try fill(nest)
        let casks = String(decoding: Self.casks, as: UTF8.self).replacing("/Applications/Firefox.app", with: firefox.path).replacing(#""artifacts":["#, with: #""artifacts":[{"uninstall":[{"quit":"org.fox"}]},"#, maxReplacements: 1)
        let brewery = Brewery(find: { brew }, catalogue: Catalogue(file: nest.dir.appending(path: "c")) { url in
            try await Task.sleep(for: .seconds(1.5))
            return url.path.contains("analytics") ? (url.path.contains("cask") ? Self.counts : Self.toolCounts) : url.path.contains("cask") ? Data(casks.utf8) : Self.tools
        })
        async let page: Void = brewery.loadCatalogue(); try await Task.sleep(for: .milliseconds(100))
        let list = try await brewery.missing(from: nest.file("Brewfile", "cask \"firefox\"\n"))
        #expect(list.packages.map(\.name) == ["Mozilla Firefox"]); await page
        brewery.restore(list); #expect(brewery.queue.map(\.verb) == [.adopt], "Homebrew won’t install over an app that’s there"); await brewery.job?.value
        try put(nest, "Firefox", "1", id: "com.someone.else"); brewery.restore(list)
        #expect(brewery.queue.map(\.verb) == [.install], "and it refuses, which is right for somebody else’s app"); await brewery.job?.value
    }
    @MainActor @Test func restoresOnlyWhatIsMissing() async throws {
        let nest = try Nest(), firefox = try put(nest, "Firefox", "1"), casks = String(decoding: Self.casks, as: UTF8.self).replacing(#""artifacts":["#, with: #""artifacts":[{"uninstall":[{"quit":"org.firefox"}]},"#, maxReplacements: 1).replacing("/Applications/Firefox.app", with: firefox.path)
        let brew = try brew(nest, Self.answers); try fill(nest)
        let brewery = Brewery(find: { brew }, catalogue: Catalogue(file: nest.dir.appending(path: "c")) { url in
            url.path.contains("analytics") ? (url.path.contains("cask") ? Self.counts : Self.toolCounts) : url.path.contains("cask") ? Data(casks.utf8) : Self.tools
        })
        let file = try nest.file("Brewfile", """
        tap "homebrew/bundle"
        tap "SomeOne/clawdia"
        tap "new/tap"
        brew "someone/clawdia/clawdia"
        brew "wireshark"
        brew "wget"
        brew "new/tap/thing"
        cask "anydesk"
        cask "firefox"
        cask "zen"
        mas "Xcode", id: 1
        """)
        let list = try await brewery.missing(from: file)
        #expect(list.sources == ["new/tap"] && list.skipped == 1 && list.strangers == ["new/tap"])
        #expect(list.packages.map(\.name) == ["wget", "thing", "Mozilla Firefox", "Zen"], "with the names people know")
        #expect(brewery.queue.isEmpty, "nothing happens before someone said yes")
        brewery.restore(list); brewery.restore(list)
        #expect(brewery.queue.count == 5)
        await brewery.job?.value
        #expect(calls(nest).filter { !["info", "services", "tap-info", "cleanup"].contains($0.split(separator: " ")[0]) }
            == ["tap new/tap", "install --formula -- wget", "install --formula -- new/tap/thing", "install --cask --adopt -- firefox", "install --cask -- zen"], "one by one, so one problem doesn’t stop the rest")
    }

    @MainActor @Test func hasNoHousekeepingWithoutHomebrew() async {
        let brewery = Brewery(find: { nil }, catalogue: Catalogue(file: URL(filePath: "/nowhere/x")) { _ in throw URLError(.notConnectedToInternet) })
        await brewery.loadHousekeeping(); await brewery.runCheckup()
        #expect(brewery.housekeeping == nil && brewery.checkup == nil && !brewery.isChecking && brewery.files(of: package("x")).isEmpty)
    }
}
