import Foundation
import RiftControl
import RiftCore

// The words shown for the choices in pickers. The raw values only tell the
// choices apart, so they stay in English.

extension RiftTimelineMode {
    var title: String {
        switch self {
        case .traffic: String(localized: "Traffic")
        case .decisions: String(localized: "Decisions")
        }
    }
}

extension RuleBulkEditFields.Action {
    var title: String {
        switch self {
        case .unchanged: String(localized: "No Change")
        case .allow: String(localized: "Allow")
        case .block: String(localized: "Block")
        case .ask: String(localized: "Ask")
        }
    }
}

extension RuleBulkEditFields.Transport {
    var title: String {
        switch self {
        case .unchanged: String(localized: "No Change")
        case .any: String(localized: "TCP or UDP")
        case .tcp: "TCP"
        case .udp: "UDP"
        }
    }
}

extension RuleBulkEditFields.Port {
    var title: String {
        switch self {
        case .unchanged: String(localized: "No Change")
        case .any: String(localized: "Any Port")
        case .these: String(localized: "These Ports")
        }
    }
}

extension RuleBulkEditFields.Note {
    var title: String {
        switch self {
        case .unchanged: String(localized: "No Change")
        case .replace: String(localized: "Replace")
        }
    }
}

extension RuleEditorFields.Action {
    var title: String {
        switch self {
        case .allow: String(localized: "Allow")
        case .block: String(localized: "Block")
        case .ask: String(localized: "Ask")
        case .notify: String(localized: "Notify")
        case .hide: String(localized: "Hide from History")
        }
    }
}

extension RuleEditorFields.ServerKind {
    var title: String {
        switch self {
        case .servers: String(localized: "These Servers")
        case .domains: String(localized: "These Domains and Subdomains")
        case .any: String(localized: "Any Server")
        case .localNetwork: String(localized: "Local Network")
        case .bonjour: "Bonjour"
        case .multicast: String(localized: "Multicast")
        case .broadcast: String(localized: "Broadcast")
        }
    }
}

extension RuleEditorFields.Priority {
    var title: String {
        switch self {
        case .normal: String(localized: "Normal")
        case .high: String(localized: "High")
        case .aboveBlocklists: String(localized: "Above Blocklists")
        }
    }
}

extension ProtocolCondition {
    var title: String {
        switch self {
        case .tcp: "TCP"
        case .udp: "UDP"
        case .anySupportedProtocol: String(localized: "TCP or UDP")
        }
    }
}

extension DirectionCondition {
    var title: String {
        switch self {
        case .outgoing: String(localized: "Outgoing")
        case .incoming: String(localized: "Incoming")
        case .bidirectional: String(localized: "Both")
        }
    }
}
