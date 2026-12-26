// Makes the signed bug list that Crow downloads. For whoever publishes Crow, not part of the app.
//   crow-feed key                                               makes a signing key if there isn't one, and prints the public half
//   crow-feed make <file rules> <behaviour rules> <output> [folders that must come out clean…]
import CrowCore
import CryptoKit
import Foundation

let keyFile = URL.homeDirectory.appending(path: ".crow/signing-key")
func fail(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }
func signingKey() throws -> Curve25519.Signing.PrivateKey {
    // GitHub Actions passes the key in; at home it's a file only you can read
    let text = try ProcessInfo.processInfo.environment["CROW_SIGNING_KEY"] ?? String(contentsOf: keyFile, encoding: .utf8)
    guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { fail("The signing key isn’t readable.") }
    return try .init(rawRepresentation: data)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "key":
    if !FileManager.default.fileExists(atPath: keyFile.path) {
        try FileManager.default.createDirectory(at: keyFile.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: keyFile.path, contents: Data(Curve25519.Signing.PrivateKey().rawRepresentation.base64EncodedString().utf8), attributes: [.posixPermissions: 0o600]) else { fail("Can’t save the key.") }
    }
    print(try signingKey().publicKey.rawRepresentation.base64EncodedString())
case "make" where args.count >= 4:
    let list = BugList(date: .now, files: try Data(contentsOf: URL(filePath: args[1])), behaviour: try Data(contentsOf: URL(filePath: args[2]))), key = try signingKey()
    guard key.publicKey.rawRepresentation == BugList.key.rawRepresentation else { fail("This key doesn’t belong to the public key in Feed.swift, so Crow would refuse the list.") }
    try await list.tryOut(on: args.dropFirst(4).map { URL(filePath: $0) })
    try list.sealed(with: key).write(to: URL(filePath: args[3]), options: .atomic)
default: fail("Usage: crow-feed key | make <file rules> <behaviour rules> <output> [clean folders…]")
}
