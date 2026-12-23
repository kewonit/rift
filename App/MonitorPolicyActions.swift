import RiftControl
import RiftCore
import Foundation

extension ControlPlaneController {
    func monitorRuleCoverage(
        for rows: [MonitorEventRow]
    ) async throws -> [String: MonitorRuleCoverage] {
#if DEBUG
        if isUIFixture {
            return Dictionary(uniqueKeysWithValues: rows.map { row in
                let action = fixtureRuleActions[row.id]
                return (row.id, MonitorRuleCoverage(
                    state: action == nil ? .noRule : .exact, currentAction: action
                ))
            })
        }
#endif
        guard let repository,
              let snapshot = try await monitorCoverageCache.snapshot(load: {
                  try await repository.ruleWorkspaceSnapshot()
              }) else { return [:] }
        let enforcementState = PolicyEnforcementPresentation.state(
            persistedState: snapshot.enforcementState,
            desiredTuple: snapshot.desiredTuple,
            handshake: lastHandshake
        )
        return try await monitorCoverageCache.evaluate(
            rows,
            snapshot: snapshot,
            enforcementState: enforcementState
        )
    }

    /// What a rule action from the Map did.
    struct MonitorRuleChange {
        let ruleIDs: Set<UUID>
        /// `nil` when the rules already did this, so nothing was saved.
        let result: ConfigurationMutationResult?
    }

    func applyMonitorRule(
        for row: MonitorEventRow,
        action: FilterAction,
        breadth: MonitorRuleBreadth,
        duration: MonitorRuleDuration,
        elevatedOverrideConfirmed: Bool = false
    ) async throws -> MonitorRuleChange {
#if DEBUG
        if isUIFixture {
            applyFixtureRules([(row, breadth)], action: action)
            return MonitorRuleChange(ruleIDs: [], result: .enforced(backupFailed: false))
        }
#endif
        guard action != .ask,
              let target = try MonitorRuleScope.target(breadth, for: row),
              let snapshot = try await repository?.ruleWorkspaceSnapshot() else {
            throw RuleCommandError.missingConfiguration
        }
        let configuration = snapshot.configuration
        let enforcementState = PolicyEnforcementPresentation.state(
            persistedState: snapshot.enforcementState,
            desiredTuple: snapshot.desiredTuple,
            handshake: lastHandshake
        )
        let coverage = MonitorCoverageEvaluator.evaluate(
            [row], configuration: configuration, enforcementState: enforcementState,
            desiredTuple: snapshot.desiredTuple
        )[row.id] ?? MonitorRuleCoverage(state: .noRule)
        guard ![.savedPendingEnforcement, .persistedPendingProvider, .applyFailed]
            .contains(coverage.state) else {
            throw RuleCommandError.generationConflict
        }
        let overrideBlocklist = coverage.ruleIDs.contains { id in
            configuration.rules.first { $0.id == id }?.priority == .blocklistDeny
        }
        if action == .allow, overrideBlocklist, row.event.flow.direction == .incoming {
            throw RuleCommandError.incomingBlocklistOverride(coverage.ruleIDs.filter { id in
                configuration.rules.first { $0.id == id }?.priority == .blocklistDeny
            })
        }
        if action == .allow, overrideBlocklist, !elevatedOverrideConfirmed {
            throw RuleCommandError.elevatedOverrideRequiresConfirmation
        }
        let priority: RulePriority = action == .allow && overrideBlocklist ? .elevatedUser : .normal
        let now = Date()
        let expiresAt = duration.expiry(from: now)
        let ruleDraft = Self.monitorDraft(
            target, action: action, priority: priority, expiresAt: expiresAt,
            profileID: configuration.activeProfileID
        )
        try await validateManualDraft(ruleDraft, editingRuleID: nil)
        let plan = try MonitorRulePlan.plan(
            action: action,
            priority: priority,
            target: target,
            flow: row.event.flow,
            configuration: configuration,
            expiresAt: expiresAt,
            now: now
        ) { try Self.monitorRule(ruleDraft, lineageID: configuration.lineageID, now: now) }
        switch plan {
        case .alreadyDecided(let ruleID):
            return MonitorRuleChange(ruleIDs: ruleID.map { [$0] } ?? [], result: nil)
        case .overridden(let ruleID):
            throw RuleCommandError.overriddenByRule(ruleID)
        case .permanentRuleConflict(let ruleID):
            throw RuleCommandError.permanentRuleConflict(ruleID)
        case .changed(let rules, let affected):
            ruleChanges.nextChangeName = action == .deny ? String(localized: "Block") : String(localized: "Allow")
            let result = try await mutateRules(
                expectedGeneration: snapshot.generation,
                kind: "monitorExactRule"
            ) { _ in rules }
            return MonitorRuleChange(ruleIDs: affected, result: result)
        }
    }

    /// Several rows decided at once, saved as one change so one Undo reverses it.
    struct MonitorBulkChange {
        let ruleIDs: Set<UUID>
        let counts: MonitorBulkResult
        /// `nil` when nothing was saved.
        let result: ConfigurationMutationResult?
    }

    func applyMonitorRules(_ decision: MonitorBulkDecision) async throws -> MonitorBulkChange {
#if DEBUG
        if isUIFixture {
            applyFixtureRules(decision.items.map { ($0.row, $0.breadth) }, action: decision.action)
            let counts = MonitorBulkResult(outcomes: decision.items.map { _ in .changed })
            return MonitorBulkChange(ruleIDs: [], counts: counts, result: .enforced(backupFailed: false))
        }
#endif
        guard let snapshot = try await repository?.ruleWorkspaceSnapshot() else {
            throw RuleCommandError.missingConfiguration
        }
        let configuration = snapshot.configuration
        var requests: [MonitorRuleBatch.Request] = []
        // Which of the decision's rows each request is for.
        var requested: [Int] = []
        for (index, item) in decision.items.enumerated() {
            guard let target = try MonitorRuleScope.target(item.breadth, for: item.row) else { continue }
            do {
                try await validateManualDraft(
                    Self.monitorDraft(target, action: decision.action, profileID: configuration.activeProfileID),
                    editingRuleID: nil
                )
                requests.append(MonitorRuleBatch.Request(target: target, flow: item.row.event.flow))
                requested.append(index)
            } catch RuleCommandError.unavailableIdentity {}
        }
        let now = Date()
        let plan = try MonitorRuleBatch.plan(
            action: decision.action, requests: requests, configuration: configuration, now: now
        ) { target in
            try Self.monitorRule(
                Self.monitorDraft(target, action: decision.action, profileID: configuration.activeProfileID),
                lineageID: configuration.lineageID, now: now
            )
        }
        var counts = MonitorBulkResult(outcomes: decision.items.map { _ in .failed })
        for (index, outcome) in zip(requested, plan.result.outcomes) { counts.outcomes[index] = outcome }
        guard counts.hasChanges else {
            return MonitorBulkChange(ruleIDs: plan.affectedRuleIDs, counts: counts, result: nil)
        }
        ruleChanges.nextChangeName = decision.verb
        let result = try await mutateRules(
            expectedGeneration: snapshot.generation, kind: "monitorBulkRule"
        ) { _ in plan.rules }
        return MonitorBulkChange(ruleIDs: plan.affectedRuleIDs, counts: counts, result: result)
    }

    /// Applies a decision for several rows and says what it did in the result
    /// line. Returns whether every row was decided.
    @discardableResult
    func applyAndReport(_ decision: MonitorBulkDecision) async -> Bool {
        do {
            let change = try await applyMonitorRules(decision)
            let sentence = change.counts.message(for: decision)
            let attention = change.result.flatMap { $0.requiresAttention ? $0.message : nil }
            actionResults.post(
                [sentence, attention].compactMap { $0 }.joined(separator: " "),
                tone: attention != nil ? .pending : change.counts.isComplete ? .success : .failure,
                ruleIDs: change.ruleIDs, offersUndo: change.result != nil
            )
            return change.counts.isComplete
        } catch {
            actionResults.post(
                String(localized: "The rules weren’t added. Try again after Rift reconnects."), tone: .failure
            )
            return false
        }
    }

    private static func monitorDraft(
        _ target: MonitorRuleTarget,
        action: FilterAction,
        priority: RulePriority = .normal,
        expiresAt: Date? = nil,
        profileID: UUID?
    ) -> ManualRuleDraft {
        ManualRuleDraft(
            action: .filter(action), priority: priority, process: target.process,
            destination: target.destination, transport: target.transport, port: target.port,
            direction: target.direction, owner: target.owner, profileID: profileID, localGroupID: nil,
            expiresAt: expiresAt, isEnabled: true, reviewState: .reviewed,
            note: "Created from a recent connection"
        )
    }

    private static func monitorRule(_ draft: ManualRuleDraft, lineageID: UUID, now: Date) throws -> Rule {
        try Rule(
            id: UUID(), lineageID: lineageID, revision: 1, action: draft.action, priority: draft.priority,
            process: draft.process, destination: draft.destination, transportProtocol: draft.transport,
            port: draft.port, direction: draft.direction, owner: draft.owner, profileID: draft.profileID,
            localGroupID: nil, expiresAt: draft.expiresAt, isEnabled: true, reviewState: .reviewed,
            notes: draft.note, createdAt: now, modifiedAt: now
        )
    }

    /// When each app first connected to each server, from saved history.
    func monitorFirstSeen() async -> MonitorFirstSeen {
#if DEBUG
        if isUIFixture { return MonitorFirstSeen(rows: MonitorFixtureData.rows) }
#endif
        guard !isMinimalActivity, let history else { return MonitorFirstSeen() }
        let rows = (try? await history.monitorSnapshot().rows) ?? []
        return (try? await MonitorQueryWorker.run(priority: .utility) { MonitorFirstSeen(rows: rows) })
            ?? MonitorFirstSeen()
    }

#if DEBUG
    /// Marks every preview connection the rules would cover, so a preview
    /// shows what the app would.
    private func applyFixtureRules(
        _ rules: [(row: MonitorEventRow, breadth: MonitorRuleBreadth)],
        action: FilterAction
    ) {
        fixtureLastRuleRowIDs = []
        for (row, breadth) in rules {
            let flow = row.event.flow
            for other in MonitorFixtureData.rows where other.event.flow.sourceAppIdentity == flow.sourceAppIdentity {
                let covers = switch breadth {
                case .allDestinations: true
                case .thisDomain: MonitorRuleScope.domain(for: other) == MonitorRuleScope.domain(for: row)
                case .thisHost, .exactConnection: other.event.flow.observedHostname == flow.observedHostname
                }
                guard covers else { continue }
                fixtureRuleActions[other.id] = action
                fixtureLastRuleRowIDs.insert(other.id)
            }
        }
        ruleChanges.noteChange()
    }
#endif
}
