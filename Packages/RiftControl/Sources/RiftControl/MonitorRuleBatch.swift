import Foundation
import RiftCore

/// Makes several decisions as one change, so one Undo reverses all of them.
public enum MonitorRuleBatch {
    public struct Request: Sendable {
        public let target: MonitorRuleTarget
        public let flow: FlowDescriptor

        public init(target: MonitorRuleTarget, flow: FlowDescriptor) {
            self.target = target
            self.flow = flow
        }
    }

    public struct Plan: Sendable {
        public let rules: [Rule]
        public let affectedRuleIDs: Set<UUID>
        public let result: MonitorBulkResult
    }

    /// Adds each request to the rules in turn, then checks what decides every
    /// connection. A request another rule still decides is taken back out, so
    /// Rift never saves a rule that has no effect.
    public static func plan(
        action: FilterAction,
        requests: [Request],
        configuration: PolicyConfigurationDraft,
        now: Date,
        makeRule: (MonitorRuleTarget) throws -> Rule
    ) throws -> Plan {
        let scope = RuleWorkspaceQueryContext(configuration: configuration, now: now)
        var pending = requests
        var result = MonitorBulkResult()
        while true {
            var rules = configuration.rules
            var affected: Set<UUID> = []
            var changes = 0
            for request in pending {
                guard case .success(let proposal) = try MonitorRulePlan.propose(
                    action: action, priority: .normal, target: request.target, rules: rules,
                    scope: scope, expiresAt: nil, now: now, makeRule: { try makeRule(request.target) }
                ) else { continue }
                rules = proposal.rules
                affected.formUnion(proposal.affected)
                if proposal.isChange { changes += 1 }
            }
            // Compiling the rules is the slow part, so it happens once a pass.
            let decide = MonitorRulePlan.matcher(for: rules)
            var kept: [Request] = []
            for request in pending {
                let decision = decide(request.flow, configuration, now).filter
                if decision.action == action {
                    kept.append(request)
                } else if rules.first(where: { $0.id == decision.winningRuleID })?.priority == .blocklistDeny {
                    result.onBlocklist += 1
                } else {
                    result.overridden += 1
                }
            }
            if kept.count == pending.count {
                result.changed = changes
                result.alreadyDecided = kept.count - changes
                return Plan(rules: rules, affectedRuleIDs: affected, result: result)
            }
            pending = kept
        }
    }
}
