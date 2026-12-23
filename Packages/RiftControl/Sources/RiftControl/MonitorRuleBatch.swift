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
        /// One outcome for each request, in the same order.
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
        var outcomes = [MonitorBulkResult.Outcome](repeating: .failed, count: requests.count)
        var pending = Array(requests.indices)
        while true {
            var rules = configuration.rules
            var affected: Set<UUID> = []
            var changed: Set<Int> = []
            for index in pending {
                let target = requests[index].target
                guard case .success(let proposal) = try MonitorRulePlan.propose(
                    action: action, priority: .normal, target: target, rules: rules,
                    scope: scope, expiresAt: nil, now: now, makeRule: { try makeRule(target) }
                ) else { continue }
                rules = proposal.rules
                affected.formUnion(proposal.affected)
                if proposal.isChange { changed.insert(index) }
            }
            // Compiling the rules is the slow part, so it happens once a pass.
            let decide = MonitorRulePlan.matcher(for: rules)
            let kept = pending.filter { index in
                let decision = decide(requests[index].flow, configuration, now).filter
                if decision.action == action { return true }
                let winner = rules.first { $0.id == decision.winningRuleID }
                outcomes[index] = winner?.priority == .blocklistDeny ? .onBlocklist : .overridden
                return false
            }
            if kept.count == pending.count {
                for index in kept { outcomes[index] = changed.contains(index) ? .changed : .alreadyDecided }
                return Plan(rules: rules, affectedRuleIDs: affected, result: MonitorBulkResult(outcomes: outcomes))
            }
            pending = kept
        }
    }
}
