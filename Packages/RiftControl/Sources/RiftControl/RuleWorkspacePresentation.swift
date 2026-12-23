import RiftCore
import Foundation

public enum RuleWorkspacePresentation {
    public static func process(_ condition: ProcessCondition) -> String {
        switch condition {
        case .anyProcess:
            String(localized: "Any application", bundle: .module)
        case .exact(let identity):
            self.identity(identity)
        case .appViaHelper(let app, let helper):
            String(localized: "\(identity(app)) via \(identity(helper))", bundle: .module,
                   comment: "An app, then the helper process that connects for it")
        }
    }

    public static func identity(_ identity: ProcessIdentity) -> String {
        let value: String
        switch identity {
        case .applePlatform(let signed):
            value = "Apple • \(signed.signingIdentifier)"
        case .developerID(let signed):
            value = "Developer ID • \(signed.signingIdentifier)"
        case .appStore(let signed):
            value = "App Store • \(signed.signingIdentifier)"
        case .otherSigner(_, let identifier):
            value = String(localized: "Signed • \(identifier)", bundle: .module)
        case .adHoc(let hash):
            value = String(localized: "Ad hoc • \(String(hash.description.prefix(12)))…", bundle: .module)
        case .unsigned(let path, _):
            value = String(localized: "Unsigned • \(path)", bundle: .module)
        }
        return DisplaySanitizer.plainText(value)
    }

    public static func endpointClass(_ value: EndpointClass) -> String {
        switch value {
        case .loopback: String(localized: "This Mac (loopback)", bundle: .module)
        case .linkLocal: String(localized: "Link-local network", bundle: .module)
        case .broadcast: String(localized: "Broadcast", bundle: .module)
        case .multicast: String(localized: "Multicast", bundle: .module)
        case .bonjour: "Bonjour"
        case .localNetwork: String(localized: "Local network", bundle: .module)
        }
    }
}
