import Foundation
import RiftCore
import Security

/// The developer's name from the certificate that signed an app, such as
/// "Slack Technologies, Inc.". Apple checks the name before it issues one.
public enum CodeSignerName {
    /// Nil unless `bundle` still carries a signature from the identity's team.
    public static func read(bundle: URL, identity: ProcessIdentity) -> String? {
        guard case .developerID(let code) = identity, let team = code.teamIdentifier,
              team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        let source = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        // The app's files were checked when Rift found the bundle, so only the
        // certificate is checked here.
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable)
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              SecRequirementCreateWithString(source as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(staticCode, flags, requirement) == errSecSuccess else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information
        ) == errSecSuccess,
            let certificates = (information as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
            let leaf = certificates.first else { return nil }
        var commonName: CFString?
        guard SecCertificateCopyCommonName(leaf, &commonName) == errSecSuccess, let commonName else { return nil }
        return developer(commonName: commonName as String, team: team)
    }

    /// The name in "Developer ID Application: Slack Technologies, Inc. (BQR82RBBHL)".
    static func developer(commonName: String, team: String) -> String? {
        let prefix = "Developer ID Application: ", suffix = " (\(team))"
        guard commonName.hasPrefix(prefix), commonName.hasSuffix(suffix),
              commonName.count > prefix.count + suffix.count else { return nil }
        return String(commonName.dropFirst(prefix.count).dropLast(suffix.count))
    }
}
