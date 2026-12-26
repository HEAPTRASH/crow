import CryptoKit
import Foundation

/// A running program that does what malware does, whatever file it came from.
public struct Act: Identifiable, Codable, Sendable {
    public let id: Processes.Running
    public let name, what: String
    /// Exactly what it was told to do, with whatever feeds it.
    public let command: String
    let story: String
    /// Itself, everything it started and whatever feeds it.
    var programs: Set<Processes.Running>

    /// What Crow remembers if the user allows it.
    var memory: String { "act " + SHA256.hash(data: Data(command.utf8)).map { String(format: "%02x", $0) }.joined() }
    /// "osascript" or "cat | osascript" could be running anything, so allowing one mustn't allow the next.
    var isRecognisable: Bool { !story.contains("\ninput: pipe\n") || command.prefixMatch(of: #/\S+( -l \w+| -\w*)*( \| |$)/#) == nil }

    /// Whoever started the others comes first, so a whole pipeline counts as one act.
    static func find(in programs: Set<Processes.Running>, using rules: MalwareScanner) -> [Act] {
        Processes.stories(programs).sorted { $0.program.started < $1.program.started }.compactMap { program, story, feeders in
            guard let (name, what) = try? rules.recognise(story) else { return nil }
            let command = (feeders.map(Processes.commandLine) + [String(story.split(separator: "\n")[0].dropFirst("command: ".count))]).joined(separator: " | ")
            return Act(id: program, name: name, what: what, command: command, story: story, programs: Processes.family(of: program).union(feeders))
        }
    }
}
