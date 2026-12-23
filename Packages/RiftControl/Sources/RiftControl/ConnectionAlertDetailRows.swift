import Foundation
import RiftCore
import RiftIPC

/// The facts in an alert's Details section, as labels and values.
public enum ConnectionAlertDetailRows {
    public struct Row: Sendable, Hashable, Identifiable {
        public let title: String
        public let value: String
        public var id: String { title }
    }

    /// - Parameters:
    ///   - country: where the server's address is registered, if known.
    ///   - signerName: the developer's name from the app's certificate.
    public static func rows(for prompt: PromptRequest, country: String? = nil, signerName: String? = nil) -> [Row] {
        connection(prompt, country: country) + processes(prompt, signerName: signerName)
    }

    private static func connection(_ prompt: PromptRequest, country: String?) -> [Row] {
        guard let endpoint = prompt.endpoint else {
            return [Row(title: String(localized: "Protocol", bundle: .module), value: transport(prompt))]
        }
        var rows: [Row] = []
        if prompt.direction == .incoming {
            rows.append(Row(title: String(localized: "This Mac", bundle: .module), value: endpoint.address.description))
        } else {
            rows.append(Row(
                title: String(localized: "Server", bundle: .module),
                value: endpoint.hostname?.ascii
                    ?? String(localized: "No name, only an address. Rules and blocklists that use names don’t apply.", bundle: .module)
            ))
            rows.append(Row(title: String(localized: "Address", bundle: .module), value: endpoint.address.description))
        }
        rows.append(endpoint.port.map {
            // A port is an identifier, so it has no thousands separator.
            Row(title: String(localized: "Port", bundle: .module), value: "\(String($0)) (\(transport(prompt)))")
        } ?? Row(title: String(localized: "Protocol", bundle: .module), value: transport(prompt)))
        if prompt.direction == .outgoing, let country {
            rows.append(Row(title: String(localized: "Country", bundle: .module), value: country))
        }
        if prompt.cohortCount > 1 {
            rows.append(Row(title: String(localized: "Connections", bundle: .module), value: String(prompt.cohortCount)))
        }
        return rows
    }

    private static func processes(_ prompt: PromptRequest, signerName: String?) -> [Row] {
        var rows = ProcessDetailsPresentation.rows(for: prompt.processes).filter(\.isPath)
            .map { Row(title: $0.title, value: $0.value) }
        guard let app = prompt.appIdentity ?? prompt.processIdentity else { return rows }
        // An older filter sends no paths, but unsigned code is known by its own.
        if rows.isEmpty, case .unsigned(let path, _) = app {
            rows.append(Row(title: String(localized: "Path", bundle: .module), value: DisplaySanitizer.plainText(path)))
        }
        if let helper = prompt.processIdentity, helper != app {
            rows.append(Row(title: String(localized: "App signed by", bundle: .module), value: signature(app, name: signerName)))
            rows.append(Row(title: String(localized: "Helper signed by", bundle: .module), value: signature(helper, name: nil)))
        } else {
            rows.append(Row(title: String(localized: "Signed by", bundle: .module), value: signature(app, name: signerName)))
        }
        return rows
    }

    /// The signer, and what a rule for unsigned code depends on.
    private static func signature(_ identity: ProcessIdentity, name: String?) -> String {
        switch identity {
        case .adHoc, .unsigned:
            String(localized: "\(signer(identity)). A rule for it stops working when it’s updated.", bundle: .module)
        default: signer(identity, name: name)
        }
    }

    /// Who vouches for the code.
    public static func signer(_ identity: ProcessIdentity, name: String? = nil) -> String {
        switch identity {
        case .applePlatform: return "Apple"
        case .appStore: return "Mac App Store"
        case .developerID(let code):
            let team = code.teamIdentifier.map { DisplaySanitizer.plainText($0) }
            guard let name = name.map({ DisplaySanitizer.plainText($0) }) else {
                return team.map { String(localized: "Developer ID, team \($0)", bundle: .module) }
                    ?? String(localized: "Developer ID, team unknown", bundle: .module)
            }
            return team.map { "\(name) (\($0))" } ?? name
        case .otherSigner: return String(localized: "A certificate Apple didn’t issue", bundle: .module)
        case .adHoc: return String(localized: "Only itself (ad hoc)", bundle: .module)
        case .unsigned: return String(localized: "Not signed", bundle: .module)
        }
    }

    private static func transport(_ prompt: PromptRequest) -> String {
        switch prompt.transportProtocol {
        case .tcp: "TCP"
        case .udp: "UDP"
        case .unsupported(let number): String(localized: "Protocol \(String(number))", bundle: .module)
        }
    }
}
