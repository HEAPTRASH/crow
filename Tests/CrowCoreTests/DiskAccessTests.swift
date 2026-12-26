import Foundation
import Testing
@testable import CrowCore

@Suite struct DiskAccessTests {
    let nest: Nest
    init() throws { nest = try Nest() }
    @Test func aFileThatIsMissingSaysNothingEitherWay() throws {
        let missing = nest.dir.appending(path: "moved away by a macOS update"), open = try nest.file("open"), locked = try nest.file("locked", mode: 0)
        #expect(DiskAccess.isOn(asking: [missing, open]))
        #expect(!DiskAccess.isOn(asking: [missing, locked]))
        #expect(!DiskAccess.isOn(asking: [missing]))
    }
    /// macOS 27 removed the file Crow used to ask about, and Crow slept through having permission.
    @Test func atLeastOneFileCrowAsksAboutExistsOnThisMac() {
        #expect(DiskAccess.guarded.contains { var info = stat(); return lstat($0.path, &info) == 0 || errno == EPERM })
    }
}
