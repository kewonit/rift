import Foundation
import RiftCore
import RiftIPC

/// The two answers to an alert, in the order their buttons appear.
public enum ConnectionAlertButton: CaseIterable, Sendable {
    case block
    case allow

    public var action: FilterAction { self == .block ? .deny : .allow }

    public var title: String {
        switch self {
        case .block: String(localized: "Block", bundle: .module)
        case .allow: String(localized: "Allow", bundle: .module)
        }
    }

    /// The button Return presses.
    public static func defaultButton(warned: Bool) -> ConnectionAlertButton { warned ? .block : .allow }

    /// The keys that press this button, for its tooltip.
    public func keys(warned: Bool) -> String {
        // Key names stay as they are in every language.
        switch (self, warned) {
        case (.block, false): String(localized: "Esc or ⌘B", bundle: .module)
        case (.block, true): String(localized: "Return, Esc or ⌘B", bundle: .module)
        case (.allow, false): String(localized: "Return or ⌘A", bundle: .module)
        case (.allow, true): "⌘A"
        }
    }
}

/// The keys that answer an alert.
public enum ConnectionAlertKey: CaseIterable, Sendable {
    case `return`, escape, commandA, commandB

    /// What the key answers, or nil when it answers nothing. Return, Esc and ⌘A
    /// belong to the note while it's being typed. Return never allows an alert
    /// with a warning.
    public func button(warned: Bool, typingNote: Bool) -> ConnectionAlertButton? {
        switch self {
        case .return: typingNote ? nil : ConnectionAlertButton.defaultButton(warned: warned)
        case .escape: typingNote ? nil : .block
        case .commandA: typingNote ? nil : .allow
        case .commandB: .block
        }
    }

    /// Keys pressed sooner than this after an alert appears are ignored, so
    /// typing meant for another window can't answer it.
    public static let delay: TimeInterval = 1

    public static func isAccepted(at date: Date, presentedAt: Date) -> Bool {
        date.timeIntervalSince(presentedAt) >= delay
    }
}

/// How Block or Allow was pressed.
public enum ConnectionAlertPress: Sendable, Equatable {
    /// `count` is 2 for the second click of a double-click.
    case click(count: Int)
    /// A key, or an assistive app such as VoiceOver.
    case other

    /// A click longer ago than this isn't what pressed the button.
    static let maximumClickAge: TimeInterval = 1

    /// - Parameters:
    ///   - clickCount: from the app's latest event, or nil when that isn't a click.
    ///   - age: how long ago that event happened. VoiceOver presses a button
    ///     without an event, so an old click can still be the latest one.
    public init(clickCount: Int?, age: TimeInterval) {
        if let clickCount, age < Self.maximumClickAge {
            self = .click(count: clickCount)
        } else {
            self = .other
        }
    }

    /// Whether the press answers the alert. The second click of a double-click
    /// can land on the alert that replaced the one just answered.
    public func isAccepted(at date: Date, presentedAt: Date, doubleClickInterval: TimeInterval) -> Bool {
        switch self {
        case .click(let count): count <= 1 && date.timeIntervalSince(presentedAt) >= doubleClickInterval
        case .other: ConnectionAlertKey.isAccepted(at: date, presentedAt: presentedAt)
        }
    }
}

/// The two choices an alert always shows: how long to remember the answer and
/// what it covers.
public struct ConnectionAlertChoices: Sendable, Equatable {
    public var lifetime: AlertLifetime
    public var destination: AlertDestinationChoice

    public init(lifetime: AlertLifetime, destination: AlertDestinationChoice) {
        self.lifetime = lifetime
        self.destination = destination
    }

    /// The narrowest answer. An alert with a warning starts here, whatever
    /// Settings or the last answer say.
    public static let narrowest = ConnectionAlertChoices(lifetime: .once, destination: .exact)

    public static func starting(
        warned: Bool,
        lastingAvailable: Bool,
        domainAvailable: Bool,
        stored: AlertStoredDefaults
    ) -> ConnectionAlertChoices {
        guard !warned else { return narrowest }
        return ConnectionAlertChoices(
            lifetime: lastingAvailable
                ? AlertDefaults.lifetime(preset: stored.lifetime, lastUsed: stored.lastLifetime) : .once,
            destination: AlertDefaults.destination(
                preset: stored.destination, lastUsed: stored.lastDestination, domainAvailable: domainAvailable
            )
        )
    }

    /// The parts of this answer that become the new "Last used" defaults.
    ///
    /// Only This Time counts as a choice only when a lasting one was on offer.
    /// What an alert with a warning started with was Rift's choice, not the
    /// person's, so it counts only once it's changed.
    public func remembered(
        warned: Bool,
        lastingAvailable: Bool,
        domainAvailable: Bool
    ) -> (lifetime: AlertLifetime?, destination: AlertDestinationChoice?) {
        guard lastingAvailable else { return (nil, nil) }
        let forced = Self.narrowest
        let keepsDestination = lifetime != .once
            && AlertDefaults.remembersDestination(destination, domainAvailable: domainAvailable)
            && !(warned && destination == forced.destination)
        return (
            warned && lifetime == forced.lifetime ? nil : lifetime,
            keepsDestination ? destination : nil
        )
    }
}

/// What Settings and earlier answers say a new alert starts with.
public struct AlertStoredDefaults: Sendable, Equatable {
    public var lifetime: String
    public var lastLifetime: String?
    public var destination: String
    public var lastDestination: String?
    public var profile: AlertProfileChoice

    public init(
        lifetime: String = AlertDefaults.lastUsed,
        lastLifetime: String? = nil,
        destination: String = AlertDefaults.lastUsed,
        lastDestination: String? = nil,
        profile: AlertProfileChoice = .current
    ) {
        self.lifetime = lifetime
        self.lastLifetime = lastLifetime
        self.destination = destination
        self.lastDestination = lastDestination
        self.profile = profile
    }

    public init(_ defaults: UserDefaults) {
        self.init(
            lifetime: defaults.string(forKey: AlertDefaults.lifetimeKey) ?? AlertDefaults.lastUsed,
            lastLifetime: defaults.string(forKey: AlertDefaults.lastLifetimeKey),
            destination: defaults.string(forKey: AlertDefaults.destinationKey) ?? AlertDefaults.lastUsed,
            lastDestination: defaults.string(forKey: AlertDefaults.lastDestinationKey),
            profile: defaults.string(forKey: AlertDefaults.scopeKey)
                .flatMap(AlertProfileChoice.init(rawValue:)) ?? .current
        )
    }
}
