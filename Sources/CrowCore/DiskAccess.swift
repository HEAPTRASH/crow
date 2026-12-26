import Foundation

public enum DiskAccess {
    /// Every app is refused these without Full Disk Access, and macOS doesn't show a question about it.
    public static let guarded = [URL(filePath: "/Library/Application Support/com.apple.TCC/TCC.db"), URL(filePath: "/Library/Preferences/com.apple.TimeMachine.plist")]
    /// macOS has no way to ask whether Full Disk Access is on, so try to open something only it can open.
    public static func isOn(asking files: [URL] = guarded) -> Bool {
        files.contains { file in
            let fd = open(file.path, O_RDONLY); if fd >= 0 { close(fd) }
            return fd >= 0
        }
    }
}
