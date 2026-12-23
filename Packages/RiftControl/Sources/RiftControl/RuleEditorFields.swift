import Foundation
import RiftCore

/// What someone has entered in the rule editor, and the rule it makes.
public struct RuleEditorFields: Sendable, Equatable {
    public enum Action: CaseIterable, Sendable {
        case allow, block, ask, notify, hide

        public var value: RuleAction {
            switch self {
            case .allow: .filter(.allow)
            case .block: .filter(.deny)
            case .ask: .filter(.ask)
            case .notify: .notification(.notify)
            case .hide: .privacy(.hide)
            }
        }
    }

    public enum ServerKind: CaseIterable, Sendable {
        case servers, domains, any, localNetwork, bonjour, multicast, broadcast

        /// Whether the servers are typed in.
        public var isTyped: Bool { self == .servers || self == .domains }
    }

    public enum Duration: Hashable, Sendable {
        case lasting(AlertLifetime)
        /// Ends at `expiry`.
        case until
    }

    public enum Priority: CaseIterable, Sendable { case normal, high, aboveBlocklists }

    public var process: ProcessCondition = .anyProcess
    public var action: Action = .block
    public var serverKind: ServerKind = .servers
    public var servers = ""
    public var direction: DirectionCondition = .outgoing
    public var duration: Duration = .lasting(.permanent)
    public var expiry: Date
    public var transport: ProtocolCondition = .anySupportedProtocol
    public var ports = ""
    public var profileID: UUID?
    public var groupID: UUID?
    public var priority: Priority = .normal
    public var owner: OwnerCondition = .authorizedUser
    public var isEnabled = true
    public var isReviewed = true
    public var note = ""

    /// The fields for a new rule, or for editing `rule`.
    public init(rule: Rule? = nil, now: Date = Date()) {
        expiry = now.addingTimeInterval(3_600)
        guard let rule else { return }
        process = rule.process
        action = switch rule.action {
        case .filter(.allow): .allow
        case .filter(.deny): .block
        case .filter(.ask): .ask
        case .notification: .notify
        case .privacy: .hide
        }
        (serverKind, servers) = Self.servers(rule.destination)
        direction = rule.direction
        if let expiresAt = rule.expiresAt {
            duration = .until
            expiry = expiresAt
        }
        transport = rule.transportProtocol
        ports = rule.port?.text() ?? ""
        profileID = rule.profileID
        groupID = rule.localGroupID
        priority = switch rule.priority {
        case .elevatedUser: .aboveBlocklists
        case .high: .high
        case .normal, .blocklistDeny: .normal
        }
        owner = rule.owner
        isEnabled = rule.isEnabled
        isReviewed = rule.reviewState == .reviewed
        note = rule.notes
    }

    /// Whether anything under Advanced differs from a new rule, so the editor
    /// opens that part by itself.
    public var usesAdvanced: Bool {
        !ports.isEmpty || transport != .anySupportedProtocol || profileID != nil || groupID != nil
            || priority != .normal || owner != .authorizedUser || !isEnabled || !isReviewed || !note.isEmpty
    }

    /// How long the rule lasts, for its sentence.
    public var sentenceDuration: RulePlainLanguage.Duration {
        switch duration {
        case .lasting(let lifetime): lifetime.phrase.map { .lasting($0) } ?? .always
        case .until: .until(expiry)
        }
    }

    /// The rule these fields make, or the first problem with them.
    ///
    /// `initial` is the rule being edited. It keeps what it already has even
    /// if a new rule couldn't have it, such as a list of ports while the
    /// filter is off.
    public func draft(
        editing initial: Rule?,
        apps: [RuleIdentityChoice],
        filterSupportsExtendedRules: Bool,
        suffixes: PublicSuffixList = .shared,
        now: Date
    ) throws(RuleEditorProblem) -> ManualRuleDraft {
        let destination = try destination(editing: initial, suffixes: suffixes)
        if direction != .outgoing {
            switch destination {
            case .domainSet, .exactHostnameSet: throw .incomingNames
            default: break
            }
        }
        let expiresAt: Date? = switch duration {
        case .lasting(let lifetime): lifetime.duration.map { now.addingTimeInterval($0) }
        case .until: expiry
        }
        if let expiresAt, expiresAt <= now { throw .expired }
        let port = try portRange()
        guard port?.isList != true || filterSupportsExtendedRules || initial?.port == port else {
            throw .portListNeedsFilter
        }
        guard note.unicodeScalars.count <= PolicyLimits.maximumNotesScalars else { throw .noteTooLong }
        guard let app = apps.first(where: { $0.process == process }) else { throw .unavailableApp }
        guard owner != .system || Self.permitsSystem(app) else { throw .systemAccount }
        guard priority != .high || filterSupportsExtendedRules || initial?.priority == .high else {
            throw .highPriorityNeedsFilter
        }
        let rulePriority: RulePriority = switch priority {
        case .aboveBlocklists: action == .allow ? .elevatedUser : .normal
        case .high: .high
        case .normal: .normal
        }
        do {
            try Rule.validatePriorityScope(
                action: action.value, priority: rulePriority, process: process, destination: destination
            )
        } catch RuleValidationError.elevatedPriorityRequiresExactDestination {
            throw .exceptionNeedsServers
        } catch {
            throw .exceptionNeedsApp
        }
        return ManualRuleDraft(
            action: action.value, priority: rulePriority, process: process, destination: destination,
            transport: transport, port: port, direction: direction, owner: owner,
            profileID: profileID, localGroupID: groupID, expiresAt: expiresAt, isEnabled: isEnabled,
            reviewState: isReviewed ? .reviewed : .unreviewed, note: note
        )
    }

    /// Whether a rule for this app may apply to system processes. Any app
    /// can't, because that would cover all of macOS.
    public static func permitsSystem(_ choice: RuleIdentityChoice) -> Bool {
        choice.process != .anyProcess && choice.permitsSystemOwner
    }

    private func destination(
        editing initial: Rule?, suffixes: PublicSuffixList
    ) throws(RuleEditorProblem) -> DestinationCondition {
        switch serverKind {
        case .any: return .anyEndpoint
        case .localNetwork: return .endpointClass(.localNetwork)
        case .bonjour: return .endpointClass(.bonjour)
        case .multicast: return .endpointClass(.multicast)
        case .broadcast: return .endpointClass(.broadcast)
        case .servers, .domains: break
        }
        // An unchanged domain rule keeps its servers, so it can still be
        // edited if the suffix list can't be read.
        if serverKind == .domains, let initial, case .domainSet = initial.destination,
           servers == Self.servers(initial.destination).text {
            return initial.destination
        }
        do {
            return try DestinationEditorParser.parse(
                servers, domainsIncludeChildren: serverKind == .domains, suffixes: suffixes
            )
        } catch let error as DestinationEditorError {
            throw problem(error)
        } catch {
            throw .invalidServer(firstInvalidServer)
        }
    }

    private func problem(_ error: DestinationEditorError) -> RuleEditorProblem {
        switch error {
        case .empty: .noServer
        case .mixedTypes: .mixedServers
        case .malformed: .invalidServer(firstInvalidServer)
        case .overLimit: .tooManyServers
        case .childDomainsUnavailable: .subdomainsUnavailable
        case .childDomainsNeedNames: .subdomainsNeedNames
        case .wholeRegistry(let name): .wholeRegistry(name)
        case .someSubdomains: .someSubdomains
        }
    }

    private var firstInvalidServer: String {
        servers.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { name in
                guard !name.isEmpty else { return false }
                do {
                    _ = try DestinationEditorParser.parse(name, domainsIncludeChildren: false)
                    return false
                } catch DestinationEditorError.wholeRegistry, DestinationEditorError.childDomainsUnavailable {
                    return false
                } catch {
                    return true
                }
            } ?? ""
    }

    private func portRange() throws(RuleEditorProblem) -> PortRange? {
        guard ports.contains(where: { !$0.isWhitespace }) else { return nil }
        return try RuleEditorProblem.portRange(ports)
    }

    private static func servers(_ destination: DestinationCondition) -> (kind: ServerKind, text: String) {
        switch destination {
        case .ipSet(let values): (.servers, values.map(\.description).joined(separator: ", "))
        case .exactHostnameSet(let values): (.servers, values.map(\.ascii).joined(separator: ", "))
        case .domainSet(let values): (.domains, values.map(\.ascii).joined(separator: ", "))
        case .endpointClass(.localNetwork): (.localNetwork, "")
        case .endpointClass(.bonjour): (.bonjour, "")
        case .endpointClass(.multicast): (.multicast, "")
        case .endpointClass(.broadcast): (.broadcast, "")
        case .endpointClass: (.servers, "")
        case .anyEndpoint: (.any, "")
        }
    }
}

/// Something in the rule editor that has to change before the rule can be
/// saved.
public enum RuleEditorProblem: Error, Sendable, Equatable {
    case noServer
    case invalidServer(String)
    case mixedServers
    case tooManyServers
    case someSubdomains
    case subdomainsNeedNames
    case subdomainsUnavailable
    case wholeRegistry(String)
    case incomingNames
    case expired
    case invalidPort
    case tooManyPorts
    case portListNeedsFilter
    case noteTooLong
    case unavailableApp
    case systemAccount
    case highPriorityNeedsFilter
    case exceptionNeedsApp
    case exceptionNeedsServers
    case exceptionOnlyAllows

    /// The field the problem is shown beside.
    public enum Field: Sendable {
        case app, action, server, direction, duration, port, priority, account, note

        public var isAdvanced: Bool {
            switch self {
            case .app, .action, .server, .direction, .duration: false
            case .port, .priority, .account, .note: true
            }
        }
    }

    public var field: Field {
        switch self {
        case .noServer, .invalidServer, .mixedServers, .tooManyServers, .someSubdomains,
             .subdomainsNeedNames, .subdomainsUnavailable, .wholeRegistry: .server
        case .incomingNames: .direction
        case .expired: .duration
        case .invalidPort, .tooManyPorts, .portListNeedsFilter: .port
        case .noteTooLong: .note
        case .unavailableApp: .app
        case .systemAccount: .account
        case .highPriorityNeedsFilter, .exceptionNeedsApp, .exceptionNeedsServers: .priority
        case .exceptionOnlyAllows: .action
        }
    }

    /// Reads a port, a range or a list.
    static func portRange(_ text: String) throws(RuleEditorProblem) -> PortRange {
        do {
            return try PortRange.parse(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch PortRangeError.tooManyRanges {
            throw .tooManyPorts
        } catch {
            throw .invalidPort
        }
    }
}
