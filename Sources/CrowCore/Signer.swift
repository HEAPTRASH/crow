import Foundation
import Security

/// Who vouches for a program.
public enum Signer: Hashable, Sendable {
    case apple, developer(String), nobody, missing

    public init(of path: String) {
        guard FileManager.default.fileExists(atPath: path) else { self = .missing; return }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess, let code else { self = .nobody; return }
        func meets(_ rule: String) -> Bool {
            var requirement: SecRequirement?
            return SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess
                && SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement) == errSecSuccess
        }
        if meets("anchor apple") { self = .apple; return }
        var info: CFDictionary?
        guard meets("anchor apple generic"), SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let leaf = ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first,
              let name = SecCertificateCopySubjectSummary(leaf) as String? else { self = .nobody; return }
        self = .developer(name.replacing(#/^[^:]*: /#, with: "").replacing(#/ \([A-Z0-9]{10}\)$/#, with: ""))
    }
}
