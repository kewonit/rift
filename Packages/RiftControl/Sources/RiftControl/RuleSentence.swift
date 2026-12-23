import Foundation
import RiftCore

extension RulePlainLanguage {
    /// How long a rule in a sentence lasts.
    public enum Duration: Sendable, Hashable {
        case always
        /// A length of time, such as “one hour”.
        case lasting(String)
        case until(Date)
    }

    /// What a rule does, in one sentence: “Blocks Slack from slack.com and
    /// subdomains.” `application` is what `application(_:name:)` returns.
    public static func sentence(
        action: RuleAction,
        application: String,
        destination: DestinationCondition,
        transport: ProtocolCondition = .anySupportedProtocol,
        port: PortRange?,
        direction: DirectionCondition,
        duration: Duration = .always,
        now: Date = Date()
    ) -> String {
        // The port and the duration each begin with a space, so a sentence
        // reads the same with or without them.
        let onPort = portPhrase(port, transport: transport)
        let time = durationPhrase(duration, now: now)
        switch direction {
        case .outgoing:
            return outgoing(action, application, serverPhrase(destination), onPort, time)
        case .incoming:
            return incoming(action, application, placePhrase(destination, incoming: true) + onPort, time)
        case .bidirectional:
            return bothWays(action, application, placePhrase(destination, incoming: false) + onPort, time)
        }
    }

    /// The sentence for a saved rule. A blocklist rule holds hundreds of
    /// servers, so its sentence names the blocklist instead.
    public static func sentence(
        _ rule: Rule,
        application: String,
        blocklistName: String? = nil,
        duration: Duration = .always
    ) -> String {
        if case .blocklist = rule.source {
            guard let blocklistName else {
                return String(localized: "Blocks servers in a blocklist.", bundle: .module)
            }
            let name = DisplaySanitizer.plainText(blocklistName)
            return String(localized: "Blocks servers in the blocklist “\(name)”.", bundle: .module)
        }
        return sentence(
            action: rule.action, application: application, destination: rule.destination,
            transport: rule.transportProtocol, port: rule.port, direction: rule.direction,
            duration: duration
        )
    }

    /// The app in a rule sentence: “any app”, “Slack” or “Slack via Slack
    /// Helper”. `name` gives the name to show for one identity.
    public static func application(
        _ process: ProcessCondition,
        name: (ProcessIdentity) -> String
    ) -> String {
        switch process {
        case .anyProcess:
            String(localized: "any app", bundle: .module, comment: "The app in a rule sentence, like “Blocks any app from slack.com.”")
        case .exact(let identity):
            name(identity)
        case .appViaHelper(let app, let helper):
            String(localized: "\(name(app)) via \(name(helper))", bundle: .module,
                   comment: "An app, then the helper process that connects for it")
        }
    }

    /// Each server a rule names, one per line in the inspector.
    public static func servers(_ destination: DestinationCondition) -> [String] {
        switch destination {
        case .ipSet(let values): values.map(\.description)
        case .exactHostnameSet(let values): values.map(\.ascii)
        case .domainSet(let values): values.map { server(.domainSet([$0])) }
        case .endpointClass, .anyEndpoint: [server(destination)]
        }
    }

    // MARK: Parts of a sentence

    private static func outgoing(
        _ action: RuleAction, _ app: String, _ server: String, _ port: String, _ time: String
    ) -> String {
        switch action {
        case .filter(.deny):
            String(localized: "Blocks \(app) from \(server)\(port)\(time).", bundle: .module)
        case .filter(.allow):
            String(localized: "Allows \(app) to connect to \(server)\(port)\(time).", bundle: .module)
        case .filter(.ask):
            String(localized: "Asks before \(app) connects to \(server)\(port)\(time).", bundle: .module)
        case .notification:
            String(localized: "Notifies you when \(app) connects to \(server)\(port)\(time).", bundle: .module)
        case .privacy:
            String(localized: "Hides connections from \(app) to \(server)\(port) on the Map and in history\(time).", bundle: .module)
        }
    }

    /// `place` says where, and on which port. Both are optional.
    private static func incoming(_ action: RuleAction, _ app: String, _ place: String, _ time: String) -> String {
        switch action {
        case .filter(.deny):
            String(localized: "Blocks incoming connections to \(app)\(place)\(time).", bundle: .module)
        case .filter(.allow):
            String(localized: "Allows incoming connections to \(app)\(place)\(time).", bundle: .module)
        case .filter(.ask):
            String(localized: "Asks about incoming connections to \(app)\(place)\(time).", bundle: .module)
        case .notification:
            String(localized: "Notifies you about incoming connections to \(app)\(place)\(time).", bundle: .module)
        case .privacy:
            String(localized: "Hides incoming connections to \(app)\(place) on the Map and in history\(time).", bundle: .module)
        }
    }

    private static func bothWays(_ action: RuleAction, _ app: String, _ place: String, _ time: String) -> String {
        switch action {
        case .filter(.deny):
            String(localized: "Blocks connections to and from \(app)\(place)\(time).", bundle: .module)
        case .filter(.allow):
            String(localized: "Allows connections to and from \(app)\(place)\(time).", bundle: .module)
        case .filter(.ask):
            String(localized: "Asks about connections to and from \(app)\(place)\(time).", bundle: .module)
        case .notification:
            String(localized: "Notifies you about connections to and from \(app)\(place)\(time).", bundle: .module)
        case .privacy:
            String(localized: "Hides connections to and from \(app)\(place) on the Map and in history\(time).", bundle: .module)
        }
    }

    /// The servers inside a sentence. A long list ends with how many more.
    private static func serverPhrase(_ destination: DestinationCondition) -> String {
        switch destination {
        case .ipSet(let values):
            return shortList(values.map(\.description))
        case .exactHostnameSet(let values):
            return shortList(values.map(\.ascii))
        case .domainSet(let values):
            guard values.count > longestList else { return server(destination) }
            let shown = values.prefix(longestList - 1).map(\.ascii).joined(separator: ", ")
            return String(localized: "\(shown), \(values.count - longestList + 1) more domains and subdomains", bundle: .module)
        case .endpointClass(let value):
            return switch value {
            case .localNetwork: String(localized: "the local network", bundle: .module)
            case .broadcast: String(localized: "broadcast addresses", bundle: .module)
            case .multicast: String(localized: "multicast addresses", bundle: .module)
            case .bonjour: "Bonjour"
            case .loopback: String(localized: "this Mac", bundle: .module)
            case .linkLocal: String(localized: "the link-local network", bundle: .module)
            }
        case .anyEndpoint:
            return String(localized: "any server", bundle: .module, comment: "Inside a rule sentence")
        }
    }

    private static let longestList = 3

    private static func shortList(_ names: [String]) -> String {
        guard names.count > longestList else { return RiftLocale.list(names) }
        let shown = names.prefix(longestList - 1).joined(separator: ", ")
        return String(localized: "\(shown) and \(names.count - longestList + 1) more servers", bundle: .module)
    }

    /// Where a rule about incoming connections applies. The address of an
    /// incoming connection is this Mac's own, but the local network is where
    /// it comes from.
    private static func placePhrase(_ destination: DestinationCondition, incoming: Bool) -> String {
        switch destination {
        case .anyEndpoint: ""
        case .endpointClass(.localNetwork):
            incoming
                ? String(localized: " from the local network", bundle: .module)
                : String(localized: " on the local network", bundle: .module)
        default: String(localized: " at \(serverPhrase(destination))", bundle: .module)
        }
    }

    private static func portPhrase(_ port: PortRange?, transport: ProtocolCondition) -> String {
        let name: String? = switch transport {
        case .tcp: "TCP"
        case .udp: "UDP"
        case .anySupportedProtocol: nil
        }
        // A port is an identifier, so it's never written with a thousands separator.
        switch (port, name) {
        case (nil, nil): return ""
        case (nil, let name?): return String(localized: " over \(name)", bundle: .module, comment: "TCP or UDP")
        case (let port?, let name):
            let label = [name, port.text(rangeSeparator: "–")].compactMap { $0 }
            if port.singlePort != nil {
                guard label.count == 2 else { return String(localized: " on port \(label[0])", bundle: .module) }
                return String(localized: " on \(label[0]) port \(label[1])", bundle: .module, comment: "Like “ on TCP port 443”")
            }
            guard label.count == 2 else { return String(localized: " on ports \(label[0])", bundle: .module) }
            return String(localized: " on \(label[0]) ports \(label[1])", bundle: .module, comment: "Like “ on TCP ports 80, 443”")
        }
    }

    private static func durationPhrase(_ duration: Duration, now: Date) -> String {
        switch duration {
        case .always:
            return ""
        case .lasting(let time):
            return String(localized: " for \(time)", bundle: .module, comment: "How long a rule lasts, like “ for one hour”")
        case .until(let date):
            let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
            let end = date.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
            return String(localized: " until \(end)", bundle: .module, comment: "When a rule ends, like “ until 3:40 PM”")
        }
    }
}
