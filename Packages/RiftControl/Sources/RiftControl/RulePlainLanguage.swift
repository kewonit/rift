import Foundation
import RiftCore

/// Describes rules, and changes to them, in the words someone would use
/// themselves. `RuleSentence.swift` has the sentence for a whole rule.
public enum RulePlainLanguage {
    /// What a rule covers, for a table cell or a sentence: “slack.com and
    /// subdomains”, “198.51.100.7” or “Any server”.
    public static func server(_ rule: Rule) -> String {
        if case .blocklist = rule.source { return String(localized: "Servers in the blocklist", bundle: .module) }
        return server(rule.destination)
    }

    public static func server(_ destination: DestinationCondition) -> String {
        switch destination {
        case .ipSet(let values):
            values.map(\.description).joined(separator: ", ")
        case .exactHostnameSet(let values):
            values.map(\.ascii).joined(separator: ", ")
        case .domainSet(let values):
            String(localized: "\(values.map(\.ascii).joined(separator: ", ")) and subdomains", bundle: .module,
                   comment: "A domain and every name under it, such as “slack.com and subdomains”")
        case .endpointClass(let value): RuleWorkspacePresentation.endpointClass(value)
        case .anyEndpoint: String(localized: "Any server", bundle: .module)
        }
    }

    public static func change(
        action: FilterAction,
        application: String,
        destination: String,
        port: UInt16?,
        incoming: Bool = false,
        forOneHour: Bool = false,
        lasting: String? = nil,
        isPreview: Bool = false
    ) -> String {
        // The port and duration are optional phrases that each begin with a
        // space, so a sentence reads the same with or without them.
        // A port is an identifier, so it's never written with a thousands separator.
        let onPort = port.map { String(localized: " on port \(String($0))", bundle: .module) } ?? ""
        let phrase = lasting ?? (forOneHour ? String(localized: "one hour", bundle: .module) : nil)
        let duration = phrase.map {
            String(localized: " for \($0)", bundle: .module, comment: "How long a rule lasts, like “ for one hour”")
        } ?? ""
        if incoming {
            return switch (action == .deny, isPreview) {
            case (true, true):
                String(localized: "Incoming connections to \(application)\(onPort) will be blocked\(duration).", bundle: .module)
            case (true, false):
                String(localized: "Incoming connections to \(application)\(onPort) are now blocked\(duration).", bundle: .module)
            case (false, true):
                String(localized: "Incoming connections to \(application)\(onPort) will be allowed\(duration).", bundle: .module)
            case (false, false):
                String(localized: "Incoming connections to \(application)\(onPort) are now allowed\(duration).", bundle: .module)
            }
        }
        return switch (action == .deny, isPreview) {
        case (true, true):
            String(localized: "\(application) will be blocked from \(destination)\(onPort)\(duration).", bundle: .module)
        case (true, false):
            String(localized: "\(application) is now blocked from \(destination)\(onPort)\(duration).", bundle: .module)
        case (false, true):
            String(localized: "\(application) will be able to connect to \(destination)\(onPort)\(duration).", bundle: .module)
        case (false, false):
            String(localized: "\(application) can now connect to \(destination)\(onPort)\(duration).", bundle: .module)
        }
    }
}
