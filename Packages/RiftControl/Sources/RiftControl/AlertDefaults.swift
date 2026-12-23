import Foundation
import RiftCore

/// How long an answer given in an alert lasts. The raw value is what Settings
/// stores, so values saved by earlier versions keep working.
public enum AlertLifetime: String, CaseIterable, Identifiable, Sendable {
    case once = "Once"
    case fiveMinutes = "Five minutes"
    case fifteenMinutes = "Fifteen minutes"
    case oneHour = "One hour"
    case oneDay = "One day"
    case oneWeek = "One week"
    case permanent = "Always"

    public var id: String { rawValue }

    /// Reads a stored value, including "Permanent" from earlier versions.
    public init?(stored: String) {
        if stored == "Permanent" {
            self = .permanent
        } else {
            self.init(rawValue: stored)
        }
    }

    /// How long a rule made with this lifetime lasts. `nil` for Once, which
    /// makes no rule, and for Always, which never expires.
    public var duration: TimeInterval? {
        switch self {
        case .once, .permanent: nil
        case .fiveMinutes: 300
        case .fifteenMinutes: 900
        case .oneHour: 3_600
        case .oneDay: 86_400
        case .oneWeek: 604_800
        }
    }

    /// The words in the alert's Remember menu and in Settings. The raw value is
    /// what's stored, so it stays in English.
    public var menuTitle: String {
        switch self {
        case .once: String(localized: "Only This Time", bundle: .module)
        case .fiveMinutes: String(localized: "For 5 Minutes", bundle: .module)
        case .fifteenMinutes: String(localized: "For 15 Minutes", bundle: .module)
        case .oneHour: String(localized: "For 1 Hour", bundle: .module)
        case .oneDay: String(localized: "For 1 Day", bundle: .module)
        case .oneWeek: String(localized: "For 1 Week", bundle: .module)
        case .permanent: String(localized: "Always", bundle: .module)
        }
    }

    public var displayName: String { menuTitle }

    /// How long a rule lasts, as the end of a sentence, or nil when the
    /// answer makes no rule that expires.
    public var phrase: String? {
        switch self {
        case .once, .permanent: nil
        case .fiveMinutes: String(localized: "five minutes", bundle: .module)
        case .fifteenMinutes: String(localized: "fifteen minutes", bundle: .module)
        case .oneHour: String(localized: "one hour", bundle: .module)
        case .oneDay: String(localized: "one day", bundle: .module)
        case .oneWeek: String(localized: "one week", bundle: .module)
        }
    }
}

/// What a rule made from an alert covers.
public enum AlertDestinationChoice: String, CaseIterable, Identifiable, Sendable {
    case exact = "This destination"
    case anyPort = "This destination, any port"
    case domain = "This domain"
    case any = "Any destination"

    public var id: String { rawValue }

    /// The words in the alert's Apply To menu. An incoming rule covers this
    /// Mac's address and port, not a server. Leave out a `domain` too long for
    /// the menu, and show it below.
    public func menuTitle(domain: String?, incoming: Bool) -> String {
        switch self {
        case .exact where incoming: String(localized: "This Address and Port", bundle: .module)
        case .anyPort where incoming: String(localized: "This Address, Any Port", bundle: .module)
        case .any where incoming: String(localized: "Any Address and Port", bundle: .module)
        case .exact: String(localized: "This Server", bundle: .module)
        case .anyPort: String(localized: "This Server, Any Port", bundle: .module)
        case .domain:
            domain.map {
                String(localized: "\($0) and Subdomains", bundle: .module,
                       comment: "A domain and every name under it, in a menu, such as “slack.com and Subdomains”")
            } ?? String(localized: "This Domain and Subdomains", bundle: .module)
        case .any: String(localized: "Any Server", bundle: .module)
        }
    }

    /// The choices an alert offers. A domain needs a name to take it from.
    public static func offered(domainAvailable: Bool) -> [AlertDestinationChoice] {
        [.exact, .anyPort, .domain, .any].filter { $0 != .domain || domainAvailable }
    }

    public var ruleScope: AlertDestinationScope {
        switch self {
        case .exact: .exactObservedEndpoint
        case .anyPort: .observedDestinationAnyPort
        case .domain: .observedDomain
        case .any: .anyEndpoint
        }
    }
}

/// Which profiles a rule made from an alert applies to. The raw value is what
/// Settings stores, so it stays in English.
public enum AlertProfileChoice: String, CaseIterable, Identifiable, Sendable {
    case current = "Current profile"
    case all = "All profiles"

    public var id: String { rawValue }

    /// An alert with a warning starts with the current profile, whatever
    /// Settings says. Without an active profile, a rule applies to all of them.
    public static func starting(
        warned: Bool,
        hasActiveProfile: Bool,
        stored: AlertStoredDefaults
    ) -> AlertProfileChoice {
        guard hasActiveProfile else { return .all }
        return warned ? .current : stored.profile
    }

    public func menuTitle(current name: String) -> String {
        switch self {
        case .current: DisplaySanitizer.plainText(name)
        case .all: String(localized: "All Profiles", bundle: .module)
        }
    }
}

/// What a new alert preselects. Each preset is either a fixed choice or
/// "Last used", which follows the most recent lasting answer. With nothing
/// used yet, an alert offers a rule that lasts, for the whole domain, so the
/// same app doesn't ask again for the next name under it.
public enum AlertDefaults {
    public static let lastUsed = "Last used"

    public static let lifetimeKey = "alertDefaultLifetime"
    public static let destinationKey = "alertDefaultDestination"
    public static let scopeKey = "alertDefaultScope"
    public static let lastLifetimeKey = "alertLastLifetime"
    public static let lastDestinationKey = "alertLastDestination"

    public static let factoryLifetime = AlertLifetime.permanent
    public static let factoryDestination = AlertDestinationChoice.domain

    /// The destination choices a preset can name. Any destination is left
    /// out because an alert never preselects it.
    public static let presetDestinations: [AlertDestinationChoice] = [.exact, .anyPort, .domain]

    public static func lifetime(preset: String, lastUsed: String?) -> AlertLifetime {
        if preset == Self.lastUsed {
            return lastUsed.flatMap(AlertLifetime.init(stored:)) ?? factoryLifetime
        }
        return AlertLifetime(stored: preset) ?? factoryLifetime
    }

    /// A domain choice falls back to the exact destination when the
    /// connection has no name to take a domain from, such as an IP-only or
    /// incoming connection.
    public static func destination(
        preset: String,
        lastUsed: String?,
        domainAvailable: Bool
    ) -> AlertDestinationChoice {
        let stored = preset == Self.lastUsed ? lastUsed : preset
        var wanted = stored.flatMap(AlertDestinationChoice.init(rawValue:)) ?? factoryDestination
        if wanted == .any { wanted = factoryDestination }
        if wanted == .domain, !domainAvailable { return .exact }
        return wanted
    }

    /// Whether an answer becomes the new "Last used" destination. An answer
    /// to an alert that couldn't offer a domain doesn't count, so one IP-only
    /// connection doesn't undo a domain preference.
    public static func remembersDestination(
        _ choice: AlertDestinationChoice,
        domainAvailable: Bool
    ) -> Bool {
        domainAvailable && choice != .any
    }

    /// A stored lifetime preset, or "Last used" when it isn't one Rift knows.
    public static func normalizedLifetimePreset(_ stored: String) -> String {
        if stored == Self.lastUsed { return stored }
        return AlertLifetime(stored: stored)?.rawValue ?? Self.lastUsed
    }

    /// A stored destination preset, or "Last used" when it isn't one Rift knows.
    public static func normalizedDestinationPreset(_ stored: String) -> String {
        if stored == Self.lastUsed { return stored }
        guard let choice = AlertDestinationChoice(rawValue: stored),
              presetDestinations.contains(choice) else { return Self.lastUsed }
        return stored
    }
}
