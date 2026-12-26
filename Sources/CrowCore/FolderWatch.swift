import CoreServices
import Foundation

/// Calls back with files and folders that were just added or changed.
public final class FolderWatch {
    private final class Box { let call: @Sendable ([URL]) -> Void; init(_ call: @escaping @Sendable ([URL]) -> Void) { self.call = call } }
    private var stream: FSEventStreamRef?

    public init(_ folders: [URL], delay: Double = 2, onChange: @escaping @Sendable ([URL]) -> Void) {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(Box(onChange)).toOpaque(), retain: nil, release: { Unmanaged<Box>.fromOpaque($0!).release() }, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, paths, flags, _ in
            let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            var changed: [URL] = []
            for (i, path) in paths.enumerated() {
                let flag = Int(flags[i]), isFile = flag & kFSEventStreamEventFlagItemIsFile != 0
                // a folder moved in arrives as one event for the folder, with nothing about its contents
                let arrived = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagMustScanSubDirs | (isFile ? kFSEventStreamEventFlagItemModified : 0)
                let url = URL(filePath: path)
                if flag & arrived != 0, !changed.contains(url), FileManager.default.fileExists(atPath: path) { changed.append(url) }
            }
            if !changed.isEmpty { Unmanaged<Box>.fromOpaque(info!).takeUnretainedValue().call(changed) }
        }, &context, folders.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), delay, UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .global(qos: .utility))
        FSEventStreamStart(stream)
    }
    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
    }
}
