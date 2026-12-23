import RiftCore
import Foundation

/// Why a rule in the editor wouldn't do what it says.
public enum RuleConflict: Sendable, Hashable {
    /// This rule already does everything the new one does.
    case duplicate(of: Rule)
    /// This rule decides instead. `server` is set when it only decides for one
    /// of several servers.
    case overridden(by: Rule, server: String?)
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
        func outcome(_ flow: FlowDescriptor) -> Outcome {
            outcomeOf(
                candidate, matcher.decision(for: flow, context: context, mode: configuration.operationMode),
                others: others
            )
        }

        let examples = exampleConnections(for: candidate, configuration: configuration, now: now)
        let results = examples.map { (server: $0.server, outcome: outcome($0.flow)) }
        if let lost = results.first(where: { $0.outcome.winner != nil }), let winner = lost.outcome.winner {
            let losesAll = results.allSatisfy { $0.outcome.winner != nil }
            return .overridden(by: winner, server: losesAll ? nil : lost.server)
        }
        if let duplicate = RuleRedundancy.rule(replacing: candidate, in: others, now: now) {
            return .duplicate(of: duplicate)
        }
        let recent = environment.samples.map { outcome($0.event.flow) }.filter(\.matches)
        if let winner = recent.first?.winner, recent.allSatisfy({ $0.winner != nil }) {
            return .overridden(by: winner, server: nil)
        }
        return nil
    }

    private struct Outcome {
        let matches: Bool
        /// The rule with a different action that decides instead.
        let winner: Rule?
    }

    private static func outcomeOf(_ candidate: Rule, _ decision: Decision, others: [Rule]) -> Outcome {
        let affecting: [UUID]
        let winnerID: UUID?
        switch candidate.action {
        case .filter: (affecting, winnerID) = (decision.filter.affectingRuleIDs, decision.filter.winningRuleID)
        case .notification:
            (affecting, winnerID) = (decision.notification.affectingRuleIDs, decision.notification.winningRuleID)
        case .privacy: (affecting, winnerID) = (decision.privacy.affectingRuleIDs, decision.privacy.winningRuleID)
        }
        guard affecting.contains(candidate.id) else { return Outcome(matches: false, winner: nil) }
        guard let winnerID, winnerID != candidate.id,
              let winner = others.first(where: { $0.id == winnerID }), winner.action != candidate.action else {
            return Outcome(matches: true, winner: nil)
        }
        return Outcome(matches: true, winner: winner)
    }

    /// One made-up connection to each server the rule names, on a port and
    /// protocol it covers.
    private static func exampleConnections(
        for rule: Rule,
        configuration: PolicyConfigurationDraft,
        now: Date
    ) -> [(server: String, flow: FlowDescriptor)] {
        // Addresses reserved for documentation, so no rule is about them.
        guard let placeholder = try? IPAddress("192.0.2.1") else { return [] }
        let targets: [(server: String, address: IPAddress, host: DomainName?, classes: Set<EndpointClass>)] =
            switch rule.destination {
            case .ipSet(let values): values.map { ($0.description, $0.lowerBound, nil, []) }
            case .exactHostnameSet(let values), .domainSet(let values):
                values.map { ($0.ascii, placeholder, $0, []) }
            case .endpointClass(let value): [("", placeholder, nil, [value])]
            case .anyEndpoint: [("", placeholder, nil, [])]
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
        return targets.map { target in
            let endpoint = Endpoint(
                address: target.address, port: rule.port?.lowerBound ?? 443, hostname: target.host,
                hostnameCoverage: target.host == nil ? .absent : .observed, classes: target.classes,
                interfaceSnapshotGeneration: 0
            )
            return (target.server, FlowDescriptor(
                flowID: previewRuleID, observedAt: now, sourceAppIdentity: app, sourceProcessIdentity: process,
                owner: owner, direction: rule.direction == .incoming ? .incoming : .outgoing,
                transportProtocol: rule.transportProtocol == .udp ? .udp : .tcp,
                localEndpoint: rule.direction == .incoming ? endpoint : nil, remoteEndpoint: endpoint,
                observedHostname: target.host,
                metadataConfidence: [.appIdentity, .processIdentity, .endpoint, .observedHostname, .owner]
            ))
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
