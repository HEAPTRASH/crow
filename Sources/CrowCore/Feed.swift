import CryptoKit
import Foundation

/// The rules Crow doesn't get from macOS. Signed, so only Crow's own lists are ever used.
public struct BugList: Codable, Sendable {
    public let date: Date
    /// Rules for files, and rules for what programs do.
    public let files, behaviour: Data
    /// Fingerprints of files that were flagged by mistake. Missing in lists made before Crow 0.2.
    public var fine: Set<String>?
    public init(date: Date, files: Data, behaviour: Data, fine: Set<String>? = nil) { self.date = date; self.files = files; self.behaviour = behaviour; self.fine = fine }

    /// The other half of the key in ~/.crow/signing-key.
    public static let key = try! Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: "pESaJ8uHtdHEaWCioA0ey+b9z5DWAFpA2oRP3GnOrO8=")!)

    /// Compressed, because the plain text contains the strings it looks for, so Crow would catch itself.
    public func sealed(with key: Curve25519.Signing.PrivateKey) throws -> Data {
        let body = try (PropertyListEncoder().encode(self) as NSData).compressed(using: .lzfse) as Data
        return try key.signature(for: body) + body
    }
    public init(sealed: Data, key: Curve25519.Signing.PublicKey = Self.key) throws {
        guard sealed.count > 64, key.isValidSignature(sealed.prefix(64), for: sealed.dropFirst(64)) else { throw MalwareScanner.Failure(errorDescription: "The bug list isn’t signed by Crow.") }
        self = try PropertyListDecoder().decode(Self.self, from: NSData(data: sealed.dropFirst(64)).decompressed(using: .lzfse) as Data)
    }
    /// Throws if a rule is broken or blames a program that's known to be fine. Whoever makes the list tries it on macOS's own files too.
    public func tryOut(on innocent: [URL], sparingApple: Bool = true) async throws {
        _ = try MalwareScanner(rules: [behaviour])
        let report = try await MalwareScanner(rules: [files], sparesApple: sparingApple).sweep(innocent, skipping: [], allowed: fine ?? []) { _ in }
        guard report.threats.isEmpty else { throw MalwareScanner.Failure(errorDescription: "The bug list blames \(report.threats.map { "\($0.file.path) (\($0.rule))" }.joined(separator: ", ")).") }
    }
}

/// Where bug lists come from: the one inside the app, and newer ones from the internet.
public struct Feed: Sendable {
    let bundled: URL?, saved: URL, source: URL, key: Curve25519.Signing.PublicKey, innocent: [URL]
    public init(bundled: URL?, saved: URL, source: URL, key: Curve25519.Signing.PublicKey = BugList.key, innocent: [URL] = [URL(filePath: "/bin"), URL(filePath: "/usr/bin")]) {
        self.bundled = bundled; self.saved = saved; self.source = source; self.key = key; self.innocent = innocent
    }

    public func newest() -> BugList? {
        [bundled, saved].compactMap { file in file.flatMap { try? BugList(sealed: Data(contentsOf: $0), key: key) } }.max { $0.date < $1.date }
    }
    /// Downloads the current list. Returns nil if it isn't newer, and throws if it can't be trusted.
    public func update() async throws -> BugList? {
        let (data, answer) = try await URLSession(configuration: .ephemeral).data(from: source)
        if let code = (answer as? HTTPURLResponse)?.statusCode, code != 200 { throw URLError(.badServerResponse) }
        let list = try BugList(sealed: data, key: key)
        if let current = newest(), current.date >= list.date { return nil }
        try await list.tryOut(on: innocent)
        try FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: saved, options: .atomic)
        return list
    }
}
