import Foundation
import RiftCore

/// What the menu bar menu contains for a given state, as plain values. The
/// app turns them into menu items, so every state can be tested here.
public struct StatusMenu: Sendable, Equatable {
    public enum Command: Sendable, Equatable {
        case fix(ProtectionStatus.Action)
        case setMode(OperationMode)
        case setProfile(UUID?)
        case reviewWaiting
        case reviewApps
        /// Names the connection by its `MonitorEventRow` ID.
        case allowForFiveMinutes(String)
        case showConnection(String)
        case showHistorySettings
        case makeRulePermanent(UUID)
        case removeRule(UUID)
        case unlock
        case openRift
        case openSettings
        case quit
    }

    /// One item. Without a command or a submenu it's only text.
    public struct Item: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let command: Command?
        public let submenu: [Item]
        /// A smaller second line, such as the time a rule has left.
        public let detail: String?
        /// The full text of a title that was shortened, or an explanation.
        public let help: String?
        /// The key that chooses the item with Command.
        public let shortcut: String?
        public let isChecked: Bool
        public let isEnabled: Bool

        init(
            _ id: String, _ title: String, command: Command? = nil, submenu: [Item] = [], detail: String? = nil,
            help: String? = nil, shortcut: String? = nil, isChecked: Bool = false, isEnabled: Bool = true
        ) {
            self.id = id
            self.title = title
            self.command = command
            self.submenu = submenu
            self.detail = detail
            self.help = help
            self.shortcut = shortcut
            self.isChecked = isChecked
            self.isEnabled = isEnabled && (command != nil || !submenu.isEmpty)
        }
    }

    public struct Profile: Sendable, Equatable {
        public let id: UUID
        public let name: String

        public init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct BlockedConnection: Sendable, Equatable {
        public let id: String
        public let app: String
        public let server: String
        /// Whether Rift can make a rule from it.
        public let canAllow: Bool

        public init(id: String, app: String, server: String, canAllow: Bool) {
            self.id = id
            self.app = app
            self.server = server
            self.canAllow = canAllow
        }
    }

    public struct TemporaryRule: Sendable, Equatable {
        public let id: UUID
        public let action: RuleAction
        public let app: String
        public let server: String
        public let expiresAt: Date

        public init(id: UUID, action: RuleAction, app: String, server: String, expiresAt: Date) {
            self.id = id
            self.action = action
            self.app = app
            self.server = server
            self.expiresAt = expiresAt
        }

        /// Nil for a rule that never expires. A rule for several servers
        /// gives their number, because a list of names doesn't fit a menu.
        public init?(_ rule: Rule, app: String) {
            guard let expiresAt = rule.expiresAt else { return nil }
            let servers = switch rule.destination {
            case .ipSet(let values): values.count
            case .exactHostnameSet(let values), .domainSet(let values): values.count
            case .endpointClass, .anyEndpoint: 1
            }
            self.init(
                id: rule.id, action: rule.action, app: app,
                server: servers > 1
                    ? String(localized: "\(servers) servers", bundle: .module) : RulePlainLanguage.server(rule),
                expiresAt: expiresAt
            )
        }
    }

    public struct State: Sendable, Equatable {
        public var status: ProtectionStatus
        /// Nil when Rift can't tell, which checks no mode.
        public var mode: OperationMode?
        public var profiles: [Profile] = []
        public var activeProfileID: UUID?
        public var waitingConnections = 0
        public var appsToReview = 0
        public var recentlyBlocked: [BlockedConnection] = []
        /// Settings › Alerts. Zero hides the submenu.
        public var recentlyBlockedLimit = 5
        public var recordsHistory = true
        public var temporaryRules: [TemporaryRule] = []
        public var isLocked = false
        /// Whether Rift has rules it can change, apart from the lock.
        public var isReady = true

        public init(status: ProtectionStatus, mode: OperationMode?) {
            self.status = status
            self.mode = mode
        }

        var canChange: Bool { isReady && !isLocked }
    }

    static let maximumTemporaryRules = 10
    private static let maximumNameLength = 40

    /// Groups of items, with a separator between each.
    public let sections: [[Item]]

    public init(_ state: State, now: Date, suffixes: PublicSuffixList = .shared) {
        let review = Self.waiting(state) + Self.apps(state) + Self.blocked(state, suffixes)
            + Self.temporary(state, now: now, suffixes)
        sections = [
            Self.status(state),
            [Self.modes(state)] + Self.profiles(state),
            review,
            state.isLocked ? [Item("unlock", String(localized: "Unlock Configuration…", bundle: .module), command: .unlock)] : [],
            [
                Item("open", String(localized: "Open Rift", bundle: .module), command: .openRift, shortcut: "o"),
                Item("settings", String(localized: "Settings…", bundle: .module), command: .openSettings, shortcut: ","),
            ],
            [Item("quit", String(localized: "Quit Rift", bundle: .module), command: .quit, shortcut: "q")],
        ].filter { !$0.isEmpty }
    }

    // MARK: Items

    /// The state in one line, then the command that fixes it. Waiting
    /// connections have their own item, so the line keeps naming the mode.
    private static func status(_ state: State) -> [Item] {
        var title = state.status.title
        if case .waiting = state.status.state, let mode = state.mode { title = ProtectionStatus.title(for: mode) }
        var items = [Item("status", title)]
        if let action = state.status.action, action != .reviewWaiting {
            items.append(Item(
                "fix", action.title, command: .fix(action), help: state.status.detail,
                isEnabled: action != .resumeRules || state.canChange
            ))
        }
        return items
    }

    private static func modes(_ state: State) -> Item {
        Item("mode", String(localized: "Mode", bundle: .module), submenu: OperationMode.choices.map { mode in
            Item(
                "mode.\(mode.rawValue)", mode.displayName, command: .setMode(mode), help: mode.summary,
                isChecked: mode == state.mode, isEnabled: state.canChange
            )
        })
    }

    private static func profiles(_ state: State) -> [Item] {
        guard !state.profiles.isEmpty else { return [] }
        let none = Item(
            "profile.none", String(localized: "None", bundle: .module), command: .setProfile(nil),
            isChecked: state.activeProfileID == nil, isEnabled: state.canChange
        )
        let named = state.profiles.map { profile in
            Item(
                "profile.\(profile.id)", clean(profile.name), command: .setProfile(profile.id),
                isChecked: profile.id == state.activeProfileID, isEnabled: state.canChange
            )
        }
        return [Item("profile", String(localized: "Profile", bundle: .module), submenu: [none] + named)]
    }

    private static func waiting(_ state: State) -> [Item] {
        let count = state.waitingConnections
        guard count > 0 else { return [] }
        let title = count == 1
            ? String(localized: "Review 1 Waiting Connection", bundle: .module)
            : String(localized: "Review \(count) Waiting Connections", bundle: .module)
        return [Item("waiting", title, command: .reviewWaiting)]
    }

    private static func apps(_ state: State) -> [Item] {
        let count = state.appsToReview
        guard count > 0 else { return [] }
        let title = count == 1
            ? String(localized: "Review 1 App", bundle: .module) : String(localized: "Review \(count) Apps", bundle: .module)
        return [Item("review", title, command: .reviewApps)]
    }

    /// Stays in the menu while it's empty, so the items below it don't move
    /// when it fills in.
    private static func blocked(_ state: State, _ suffixes: PublicSuffixList) -> [Item] {
        guard state.recentlyBlockedLimit > 0 else { return [] }
        var items = state.recentlyBlocked.prefix(state.recentlyBlockedLimit).map { connection in
            let id = "blocked.\(connection.id)"
            let names = title(app: connection.app, server: connection.server, suffixes)
            return Item(id, names.short, submenu: [
                Item(
                    "\(id).allow", String(localized: "Allow for 5 Minutes", bundle: .module),
                    command: .allowForFiveMinutes(connection.id), isEnabled: state.canChange && connection.canAllow
                ),
                Item("\(id).show", String(localized: "Show in Rift", bundle: .module), command: .showConnection(connection.id)),
            ], help: names.full)
        }
        if items.isEmpty, !state.recordsHistory {
            items = [Item(
                "blocked.history", String(localized: "Turn On History…", bundle: .module), command: .showHistorySettings
            )]
        }
        return [Item("blocked", String(localized: "Recently Blocked", bundle: .module), submenu: items)]
    }

    private static func temporary(_ state: State, now: Date, _ suffixes: PublicSuffixList) -> [Item] {
        let items = state.temporaryRules.filter { $0.expiresAt > now }.prefix(maximumTemporaryRules).map { rule in
            let id = "temporary.\(rule.id)"
            let names = title(app: rule.app, server: rule.server, suffixes)
            return Item(id, sentence(rule.action, names.short), submenu: [
                Item(
                    "\(id).permanent", String(localized: "Make Permanent", bundle: .module),
                    command: .makeRulePermanent(rule.id), isEnabled: state.canChange
                ),
                Item(
                    "\(id).remove", String(localized: "Remove", bundle: .module),
                    command: .removeRule(rule.id), isEnabled: state.canChange
                ),
            ], detail: timeLeft(until: rule.expiresAt, now: now), help: sentence(rule.action, names.full))
        }
        guard !items.isEmpty else { return [] }
        return [Item("temporary", String(localized: "Temporary Rules", bundle: .module), submenu: items)]
    }

    // MARK: Text

    /// "Slack: slack.com", with a long server name shortened from the front,
    /// and the same names in full.
    private static func title(
        app: String, server: String, _ suffixes: PublicSuffixList
    ) -> (short: String, full: String) {
        let app = clean(app)
        let short = ServerName.shortened(server, maximumLength: maximumNameLength, suffixes: suffixes)
        return ("\(app): \(DisplaySanitizer.plainText(short))", "\(app): \(DisplaySanitizer.plainText(server))")
    }

    /// A name someone else chose, without characters that could disguise it
    /// and short enough not to stretch the menu.
    private static func clean(_ name: String) -> String {
        DisplaySanitizer.plainText(name.count > maximumNameLength ? name.prefix(maximumNameLength - 1) + "…" : name)
    }

    private static func sentence(_ action: RuleAction, _ names: String) -> String {
        switch action {
        case .filter(.allow): String(localized: "Allow \(names)", bundle: .module, comment: "An app and server, like “Slack: slack.com”")
        case .filter(.deny): String(localized: "Block \(names)", bundle: .module, comment: "An app and server, like “Slack: slack.com”")
        case .filter(.ask): String(localized: "Ask about \(names)", bundle: .module, comment: "An app and server, like “Slack: slack.com”")
        default: names
        }
    }

    /// "42 minutes left". Rounds up, so a rule never reads as over while it
    /// still applies.
    static func timeLeft(until end: Date, now: Date, locale: Locale = .current) -> String {
        let seconds = max(1, end.timeIntervalSince(now).rounded(.up))
        let units: [(Double, Duration.UnitsFormatStyle.Unit)] = [(86_400, .days), (3_600, .hours), (60, .minutes), (1, .seconds)]
        let (size, unit) = units.first { seconds >= $0.0 } ?? (1, .seconds)
        let whole = (seconds / size).rounded(.up) * size
        let duration = Duration.seconds(whole).formatted(.units(allowed: [unit], width: .wide).locale(locale))
        return String(localized: "\(duration) left", bundle: .module, comment: "How long a rule still applies, like “42 minutes left”")
    }
}
