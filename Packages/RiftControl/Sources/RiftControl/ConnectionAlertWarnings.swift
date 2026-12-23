import Foundation
import RiftCore
import RiftIPC

/// A reason to look twice before answering an alert. Each one comes from facts
/// Rift already has, so none of them needs a lookup or a network request.
public enum ConnectionAlertWarning: Sendable, Hashable {
    case unidentified
    case unsigned(helper: Bool)
    case selfSigned(helper: Bool)
    case unrecognizedCertificate(helper: Bool)
    case translocated
    case internationalName

    var isAboutSignature: Bool {
        switch self {
        case .unidentified, .unsigned, .selfSigned, .unrecognizedCertificate: true
        case .translocated, .internationalName: false
        }
    }

    /// One sentence that says what's wrong. Each is whole, for the app and for
    /// its helper, so it can be translated without joining pieces.
    public var message: String {
        switch self {
        case .unidentified:
            String(localized: "Rift can’t identify this app, so it can’t remember your answer.", bundle: .module)
        case .unsigned(false):
            String(localized: "This app isn’t signed, so Rift can’t tell who made it.", bundle: .module)
        case .unsigned(true):
            String(localized: "The helper making this connection isn’t signed, so Rift can’t tell who made it.", bundle: .module)
        case .selfSigned(false):
            String(localized: "This app is signed only by itself, so Rift can’t tell who made it.", bundle: .module)
        case .selfSigned(true):
            String(localized: "The helper making this connection is signed only by itself, so Rift can’t tell who made it.", bundle: .module)
        case .unrecognizedCertificate(false):
            String(localized: "This app is signed with a certificate Apple didn’t issue, so Rift can’t confirm who made it.", bundle: .module)
        case .unrecognizedCertificate(true):
            String(localized: "The helper making this connection is signed with a certificate Apple didn’t issue, so Rift can’t confirm who made it.", bundle: .module)
        case .translocated:
            String(localized: "macOS runs this app from a temporary copy until you move it to Applications, so a rule for it won’t last.", bundle: .module)
        case .internationalName:
            String(localized: "The “xn--” in this name stands for international letters, which can imitate a name you know.", bundle: .module)
        }
    }
}

public enum ConnectionAlertWarnings {
    /// Whether an alert starts with the narrowest answer and Return blocks.
    /// Any warning is a reason to read the alert first.
    public static func isWarned(_ prompt: PromptRequest) -> Bool {
        !warnings(for: prompt).isEmpty
    }

    /// Warnings for one alert, most serious first.
    public static func warnings(for prompt: PromptRequest) -> [ConnectionAlertWarning] {
        var result: [ConnectionAlertWarning] = []
        if let app = prompt.appIdentity ?? prompt.processIdentity,
           let warning = warning(for: app, helper: false) {
            result.append(warning)
        }
        if prompt.appIdentity == nil, prompt.processIdentity == nil { result.append(.unidentified) }
        if let app = prompt.appIdentity, let helper = prompt.processIdentity, helper != app,
           let warning = warning(for: helper, helper: true) {
            result.append(warning)
        }
        if [prompt.appIdentity, prompt.processIdentity].contains(where: isTranslocated) {
            result.append(.translocated)
        }
        if let hostname = prompt.endpoint?.hostname, hasInternationalLabel(hostname) {
            result.append(.internationalName)
        }
        return result
    }

    private static func warning(
        for identity: ProcessIdentity,
        helper: Bool
    ) -> ConnectionAlertWarning? {
        switch identity {
        case .applePlatform, .developerID, .appStore: nil
        case .otherSigner: .unrecognizedCertificate(helper: helper)
        case .adHoc: .selfSigned(helper: helper)
        case .unsigned: .unsigned(helper: helper)
        }
    }

    /// Gatekeeper runs quarantined apps from a randomized read-only path.
    /// Only unsigned code carries its path, so only it can be recognized.
    private static func isTranslocated(_ identity: ProcessIdentity?) -> Bool {
        guard case .unsigned(let path, _) = identity else { return false }
        return path.hasPrefix("/private/var/folders/") && path.contains("/AppTranslocation/")
    }

    private static func hasInternationalLabel(_ name: DomainName) -> Bool {
        name.ascii.split(separator: ".").contains { $0.hasPrefix("xn--") }
    }
}
