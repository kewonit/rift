import RiftCore
import Foundation

/// Why a rule in the editor wouldn't do what it says.
public enum RuleConflict: Sendable, Hashable {
    /// This rule already does everything the new one does.
    case duplicate(of: Rule)
    /// This rule decides for everything the new one matches.
    case overridden(by: Rule)
    /// This rule decides for a part. `server` names the part when it's
    /// everything the new rule matches at that server.
    case partlyOverridden(by: Rule, server: String?)
}

public struct RulePreviewEnvironment: Sendable {
    public let configuration: PolicyConfigurationDraft
    public let samples: [MonitorEventRow]

    public init(configuration: PolicyConfigurationDraft, samples: [MonitorEventRow]) {
        self.configuration = configuration
        self.samples = Array(samples.prefix(RuleImpactPreviewEvaluator.maximumSamples))
    }
}

/// Works out what a rule would do before it's saved, with the filter's own
/// matching.
public enum RuleImpactPreviewEvaluator {
    public static let maximumSamples = 50
    private static let previewRuleID = UUID(uuid: (
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xF5, 1
    ))

    /// The rule that keeps this one from doing what it says, or nil.
    ///
    /// It tries one connection to each server the rule names, and then the
    /// recent connections the rule matches. A broad rule with a few narrower
    /// exceptions isn't a conflict, so recent connections only count when the
    /// rule decides none of them.
    public static func conflict(
        draft: ManualRuleDraft,
        editingRuleID: UUID?,
        environment: RulePreviewEnvironment,
        now: Date = Date()
    ) throws -> RuleConflict? {
        let configuration = environment.configuration
        let candidate = try candidateRule(
            draft: draft, editingRuleID: editingRuleID, configuration: configuration, now: now
        )
        let others = configuration.rules.filter { $0.id != editingRuleID }
        let othersByID = Dictionary(others.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let matcher = CompiledRuleMatcher(rules: others + [candidate])
        // Judged as if the rule's own profile and group were on, because
        // that's when it applies.
        let context = MatchContext(
            activeProfileID: candidate.profileID ?? configuration.activeProfileID,
            enabledLocalGroupIDs: configuration.enabledLocalGroupIDs
                .union(candidate.localGroupID.map { [$0] } ?? []),
            authorizedUID: configuration.authorizedUID,
            policyTime: PolicyTime(now: now, expiryMetadata: .available(alreadyExpired: []))
        )
        /// The rules that come before this one for a connection, first one
        /// first, or nil if this one doesn't match it.
        func rulesAhead(_ flow: FlowDescriptor) -> [Rule]? {
            let decision = matcher.decision(for: flow, context: context, mode: configuration.operationMode)
            let matching = affectingRuleIDs(decision, for: candidate.action)
            guard let place = matching.firstIndex(of: candidate.id) else { return nil }
            return matching[..<place].compactMap { othersByID[$0] }
        }
        func isDecidedOtherwise(_ ahead: [Rule]) -> Bool { ahead.first.map { $0.action != candidate.action } ?? false }

        let examples = exampleConnections(for: candidate, configuration: configuration, now: now)
            .map { Connection(flow: $0, ahead: rulesAhead($0) ?? []) }
        func part(_ lost: Connection, _ winner: Rule) -> RuleConflict {
            .partlyOverridden(by: winner, server: server(for: lost, winner: winner, candidate: candidate, examples: examples))
        }
        // Rules ahead of this one already apply to the same account, and their
        // groups are on, so only the other conditions are left to compare.
        if let first = examples.first, examples.allSatisfy({ isDecidedOtherwise($0.ahead) }),
           let winner = first.ahead.first(where: { rule in
               rule.action != candidate.action
                   && RuleRedundancy.conditionsCover(rule, candidate, destination: candidate.destination)
                   && examples.allSatisfy { $0.isBehind(rule) }
           }) {
            return .overridden(by: winner)
        }
        if let lost = examples.first(where: { isDecidedOtherwise($0.ahead) }), let winner = lost.ahead.first {
            return part(lost, winner)
        }
        if let duplicate = RuleRedundancy.rule(replacing: candidate, in: others, now: now) {
            return .duplicate(of: duplicate)
        }
        let recent = environment.samples.compactMap { sample in
            rulesAhead(sample.event.flow).map { Connection(flow: sample.event.flow, ahead: $0) }
        }
        if let lost = recent.first, let winner = lost.ahead.first,
           recent.allSatisfy({ isDecidedOtherwise($0.ahead) }) {
            return part(lost, winner)
        }
        return nil
    }

    private struct Connection {
        let flow: FlowDescriptor
        /// The rules that come before the one in the editor, first one first.
        let ahead: [Rule]

        func isBehind(_ rule: Rule) -> Bool { ahead.contains { $0.id == rule.id } }
    }

    private static func affectingRuleIDs(_ decision: Decision, for action: RuleAction) -> [UUID] {
        switch action {
        case .filter: decision.filter.affectingRuleIDs
        case .notification: decision.notification.affectingRuleIDs
        case .privacy: decision.privacy.affectingRuleIDs
        }
    }

    /// The server where `winner` decides for every connection the rule
    /// matches: the one the rule names, or else the one the winner names. Nil
    /// when it decides for only some of them, such as those on one port.
    private static func server(
        for connection: Connection, winner: Rule, candidate: Rule, examples: [Connection]
    ) -> String? {
        let named = member(of: candidate.destination, matching: connection.flow)
        let narrower = member(of: winner.destination, matching: connection.flow).flatMap {
            RuleRedundancy.destinationCovers(candidate.destination, $0) ? $0 : nil
        }
        return [named, narrower].compactMap { $0 }.first { server in
            RuleRedundancy.conditionsCover(winner, candidate, destination: server)
                // The rule may also name something inside this one.
                && examples.allSatisfy { member(of: server, matching: $0.flow) == nil || $0.isBehind(winner) }
        }.map(RulePlainLanguage.server)
    }

    /// The one server of a list that a connection is to.
    private static func member(
        of destination: DestinationCondition, matching flow: FlowDescriptor
    ) -> DestinationCondition? {
        switch destination {
        case .ipSet(let values):
            guard let address = flow.destinationEndpoint?.address else { return nil }
            let ranges = values.filter { $0.contains(address) }
            // Ranges can overlap. The filter uses the smallest.
            return ranges.first { range in ranges.allSatisfy { $0.contains(range.lowerBound) && $0.contains(range.upperBound) } }
                .map { .ipSet([$0]) }
        case .exactHostnameSet(let values):
            return values.first { $0 == flow.observedHostname }.map { .exactHostnameSet([$0]) }
        case .domainSet(let values):
            guard let host = flow.observedHostname else { return nil }
            return values.filter { host.isEqualToOrSubdomain(of: $0) }
                .max { $0.labelCount < $1.labelCount }.map { .domainSet([$0]) }
        case .endpointClass, .anyEndpoint:
            return nil
        }
    }

    /// One made-up connection to each server the rule names, on a port and
    /// protocol it covers.
    private static func exampleConnections(
        for rule: Rule,
        configuration: PolicyConfigurationDraft,
        now: Date
    ) -> [FlowDescriptor] {
        // An address reserved for documentation, so no rule is about it.
        guard let placeholder = try? IPAddress("192.0.2.1") else { return [] }
        let targets: [(address: IPAddress, host: DomainName?, classes: Set<EndpointClass>)] =
            switch rule.destination {
            case .ipSet(let values): values.map { ($0.lowerBound, nil, []) }
            case .exactHostnameSet(let values), .domainSet(let values): values.map { (placeholder, $0, []) }
            case .endpointClass(let value): [(placeholder, nil, [value])]
            case .anyEndpoint: [(placeholder, nil, [])]
            }
        let app: ProcessIdentity?
        let process: ProcessIdentity?
        switch rule.process {
        case .anyProcess: (app, process) = (nil, nil)
        case .exact(let identity): (app, process) = (identity, identity)
        case .appViaHelper(let parent, let helper): (app, process) = (parent, helper)
        }
        let owner: FlowOwner = switch rule.owner {
        case .authorizedUser: .user(uid: configuration.authorizedUID)
        case .specificUser(let uid): .user(uid: uid)
        case .system: .system
        }
        let incoming = rule.direction == .incoming
        return targets.map { target in
            func endpoint(_ address: IPAddress) -> Endpoint {
                Endpoint(
                    address: address, port: rule.port?.lowerBound ?? 443, hostname: target.host,
                    hostnameCoverage: target.host == nil ? .absent : .observed, classes: target.classes,
                    interfaceSnapshotGeneration: 0
                )
            }
            return FlowDescriptor(
                flowID: previewRuleID, observedAt: now, sourceAppIdentity: app, sourceProcessIdentity: process,
                owner: owner, direction: incoming ? .incoming : .outgoing,
                transportProtocol: rule.transportProtocol == .udp ? .udp : .tcp,
                // The address in a rule for incoming connections is this Mac's.
                localEndpoint: incoming ? endpoint(target.address) : nil,
                remoteEndpoint: endpoint(incoming ? placeholder : target.address),
                observedHostname: target.host,
                metadataConfidence: [.appIdentity, .processIdentity, .endpoint, .observedHostname, .owner]
            )
        }
    }

    private static func candidateRule(
        draft: ManualRuleDraft,
        editingRuleID: UUID?,
        configuration: PolicyConfigurationDraft,
        now: Date
    ) throws -> Rule {
        if let editingRuleID,
           let existing = configuration.rules.first(where: { $0.id == editingRuleID }) {
            return try RuleMutation.edited(
                existing,
                action: draft.action,
                priority: draft.priority,
                process: draft.process,
                destination: draft.destination,
                transport: draft.transport,
                port: draft.port,
                direction: draft.direction,
                owner: draft.owner,
                profileID: draft.profileID,
                localGroupID: draft.localGroupID,
                expiresAt: draft.expiresAt,
                isEnabled: draft.isEnabled,
                reviewState: draft.reviewState,
                note: draft.note,
                now: now
            )
        }
        return try Rule(
            id: previewRuleID,
            lineageID: configuration.lineageID,
            revision: 1,
            action: draft.action,
            priority: draft.priority,
            process: draft.process,
            destination: draft.destination,
            transportProtocol: draft.transport,
            port: draft.port,
            direction: draft.direction,
            owner: draft.owner,
            profileID: draft.profileID,
            localGroupID: draft.localGroupID,
            expiresAt: draft.expiresAt,
            isEnabled: draft.isEnabled,
            reviewState: draft.reviewState,
            notes: draft.note,
            createdAt: now,
            modifiedAt: now
        )
    }
}
