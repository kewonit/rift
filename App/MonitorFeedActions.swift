import AppKit
import RiftControl
import RiftCore
import SwiftUI

extension MonitorFeed {
    // MARK: Selection

    func selectionDidChange() {
        let nodes = MonitorSelectionResolver.nodes(withIDs: selection, in: hierarchy)
        if selectedNodes != nodes { selectedNodes = nodes }
        let decidable = nodes.contains(where: canDecide)
        if canDecideSelection != decidable { canDecideSelection = decidable }
        if nodes.count == 1 {
            selectedEventID = nodes[0].eventID ?? nodes[0].ruleSeedEventID
        } else if selection.count != 1 {
            selectedEventID = nil
        }
    }

    /// Keeps the same rows selected when a refresh rebuilds the list.
    func restoreSelection() {
        let target = MonitorSelectionResolver.resolve(
            selection: selection, eventID: selectedEventID, in: hierarchy
        )
        if selection != target { selection = target } else { selectionDidChange() }
    }

    /// Selects a connection another surface asked for (the menu panel, a
    /// notification, or a `rift://activity` link). If it isn't listed, a fresh
    /// load decides, because this list can be from before the window opened.
    func acceptRequestedSelection() {
        guard let target = session.requestedMonitorEventID else { return }
        if displayed.contains(where: { $0.source.id == target }) {
            resolveRequestedSelection()
        } else {
            scheduleReload(immediate: true)
        }
    }

    /// Selects the requested connection from the list just loaded, or looks in
    /// all history once before it says the connection is missing.
    func resolveRequestedSelection() {
        guard let target = session.requestedMonitorEventID else { return }
        let results = session.controlPlane.actionResults
        switch MonitorShowRequest.next(eventID: target, query: query, displayed: displayed, hierarchy: hierarchy) {
        case let .load(open):
            queryBeforeRequest = query
            query = open
            return
        case let .select(id):
            selection = [id]
            if queryBeforeRequest != nil {
                results.post(String(localized: "Filters were cleared and the time range widened to show this connection."))
            }
        case .missing:
            // Nothing was gained by widening, so the filters come back.
            if let queryBeforeRequest { query = queryBeforeRequest }
            results.post(
                rowsAreCompleteForRequest
                    ? String(localized: "That connection is no longer available. It may have been removed from history or hidden by a rule.")
                    : String(localized: "Rift couldn’t find that connection in the history it loaded."),
                tone: .failure
            )
        }
        queryBeforeRequest = nil
        session.requestedMonitorEventID = nil
    }

    // MARK: Rules

    /// The connections a row stands for. A group's rule is built from its
    /// most recent connection.
    func rows(in node: MonitorHierarchyNode) -> [MonitorEventRow] {
        node.eventIDs.compactMap { rowLookup[$0] }
            .sorted { $0.event.occurredAt > $1.event.occurredAt }
    }

    /// The connections behind every selected row, newest first.
    var selectedRows: [MonitorEventRow] {
        selectedNodes.reduce(into: Set<String>()) { $0.formUnion($1.eventIDs) }
            .compactMap { rowLookup[$0] }
            .sorted { $0.event.occurredAt > $1.event.occurredAt }
    }

    func canDecide(_ node: MonitorHierarchyNode) -> Bool {
        guard !monitorCoveragePending(node.ruleCoverage.state) else { return false }
        let rows = node.eventIDs.compactMap { rowLookup[$0] }
        return !MonitorRuleScope.options(for: rows).isEmpty
            || !MonitorBulkDecision.items(kind: node.kind, rows: rows).isEmpty
    }

    /// Allow or Block for the selection, or nil while there's nothing it can
    /// change. The toolbar, the Connection menu and its shortcuts use it.
    var decideSelection: ((FilterAction) -> Void)? {
        guard canDecideSelection, applyingEventID == nil else { return nil }
        return { self.decide($0, self.selectedNodes) }
    }

    /// One row opens the scope chooser. Several ask once, then each gets the
    /// scope its row stands for.
    func decide(_ action: FilterAction, _ nodes: [MonitorHierarchyNode]) {
        if nodes.count == 1, !MonitorRuleScope.options(for: rows(in: nodes[0])).isEmpty {
            requestRule(action, for: nodes[0])
        } else {
            pendingBulkDecision = MonitorBulkDecision(
                action: action, nodes: nodes, rows: rows(in:), name: screenName(for:)
            )
        }
    }

    func apply(_ decision: MonitorBulkDecision) {
        applyingEventID = decision.items.first?.row.id
        let controlPlane = session.controlPlane
        Task {
            defer { applyingEventID = nil }
            await controlPlane.applyAndReport(decision)
            requestPresentationRefresh()
        }
    }

    /// The app's name as the list shows it.
    private func screenName(for row: MonitorEventRow) -> String {
        let flow = row.event.flow
        let name = (flow.sourceAppIdentity ?? flow.sourceProcessIdentity)
            .flatMap { session.applicationArtwork.cachedArtworkIfAvailable(for: $0)?.displayName }
        return DisplaySanitizer.plainText(name ?? MonitorQuery.applicationLabel(row))
    }

    /// The selected connections, one line each, for the clipboard.
    func copyText(for nodes: [MonitorHierarchyNode]) -> String? {
        let lines = nodes.compactMap { rows(in: $0).first?.copyDescription }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Opens the scope chooser, so the person sees what a rule covers first.
    func requestRule(_ action: FilterAction, for node: MonitorHierarchyNode) {
        let members = rows(in: node)
        let options = MonitorRuleScope.options(for: members)
        guard let row = members.first, !options.isEmpty else { return }
        Task {
            pendingRuleRequest = MonitorRuleRequest(
                action: action, node: node, row: row, options: options,
                application: await applicationName(for: row)
            )
        }
    }

    func applyRule(
        _ request: MonitorRuleRequest,
        breadth: MonitorRuleBreadth,
        duration: MonitorRuleDuration,
        elevatedOverrideConfirmed: Bool = false
    ) {
        applyingEventID = request.row.id
        let results = session.controlPlane.actionResults
        Task {
            defer { applyingEventID = nil }
            do {
                let change = try await session.controlPlane.applyMonitorRule(
                    for: request.row, action: request.action, breadth: breadth, duration: duration,
                    elevatedOverrideConfirmed: elevatedOverrideConfirmed
                )
                report(change, request: request, breadth: breadth, duration: duration)
                requestPresentationRefresh()
            } catch ControlPlaneController.RuleCommandError.elevatedOverrideRequiresConfirmation {
                pendingOverrideChoice = (request, breadth, duration)
                pendingManagedListOverride = request.node
            } catch ControlPlaneController.RuleCommandError.overriddenByRule(let ruleID) {
                results.post(
                    String(localized: "Nothing changed, because another rule still decides this connection."),
                    tone: .failure,
                    ruleIDs: ruleID.map { [$0] } ?? []
                )
            } catch ControlPlaneController.RuleCommandError.incomingBlocklistOverride(let ruleIDs) {
                results.post(
                    String(localized: "Nothing changed. A rule would let every address on the blocklist reach this service. To let this one in, turn off its entry in Settings › Blocklists."),
                    tone: .failure,
                    ruleIDs: ruleIDs
                )
            } catch ControlPlaneController.RuleCommandError.permanentRuleConflict(let ruleID) {
                results.post(
                    String(localized: "Nothing changed, because a permanent rule does the opposite. Choose Always to change it."),
                    tone: .failure,
                    ruleIDs: [ruleID]
                )
            } catch {
                results.post(String(localized: "The rule wasn’t added. Try again after Rift reconnects."), tone: .failure)
            }
        }
    }

    private func report(
        _ change: ControlPlaneController.MonitorRuleChange,
        request: MonitorRuleRequest,
        breadth: MonitorRuleBreadth,
        duration: MonitorRuleDuration
    ) {
        let results = session.controlPlane.actionResults
        guard let result = change.result else {
            results.post(
                request.action == .deny ? String(localized: "This is already blocked.") : String(localized: "This is already allowed."),
                ruleIDs: change.ruleIDs
            )
            return
        }
        let sentence = RulePlainLanguage.change(
            action: request.action,
            application: request.application,
            destination: MonitorRuleScope.phrase(breadth, host: request.host, domain: request.domain),
            port: breadth == .exactConnection ? request.port : nil,
            incoming: request.row.event.flow.direction == .incoming,
            lasting: duration.phrase
        )
        results.post(
            result.requiresAttention ? "\(sentence) \(result.message)" : sentence,
            tone: result.requiresAttention ? .pending : .success,
            ruleIDs: change.ruleIDs,
            offersUndo: true
        )
    }

    private func applicationName(for row: MonitorEventRow) async -> String {
        let flow = row.event.flow
        if let identity = flow.sourceAppIdentity ?? flow.sourceProcessIdentity,
           let name = await session.applicationArtwork.artwork(for: identity)?.displayName {
            return DisplaySanitizer.plainText(name)
        }
        return DisplaySanitizer.plainText(MonitorQuery.applicationLabel(row))
    }

    func confirmManagedListOverride(_ node: MonitorHierarchyNode) {
        guard let choice = pendingOverrideChoice else { return }
        pendingOverrideChoice = nil
        applyRule(
            choice.request, breadth: choice.breadth, duration: choice.duration,
            elevatedOverrideConfirmed: true
        )
    }

    /// Opens the rule that decides this connection, or every matching rule when
    /// no single one does.
    func showRules(for node: MonitorHierarchyNode) {
        showRules(node.ruleCoverage.winningRuleID.map { [$0] } ?? node.ruleCoverage.ruleIDs)
    }

    func showRules(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        session.requestedRuleIDs = ids
        session.destination = .rules
    }

    /// Whether the node stands for one app and one server, which a Hide rule
    /// can name.
    func canHide(_ node: MonitorHierarchyNode) -> Bool {
        (node.eventID ?? node.ruleSeedEventID).flatMap { rowLookup[$0] }.flatMap(MonitorExactRuleSeed.make(from:)) != nil
    }

    /// Adds a Hide rule for connections like this one: the same app to the
    /// same server. They're still filtered, just left out of the Map and
    /// history.
    func hideConnections(like node: MonitorHierarchyNode) {
        guard let row = rows(in: node).first,
              let seed = MonitorExactRuleSeed.make(from: row) else { return }
        let controlPlane = session.controlPlane
        let results = controlPlane.actionResults
        let draft = ManualRuleDraft(
            action: .privacy(.hide), priority: .normal, process: seed.process, destination: seed.destination,
            transport: .anySupportedProtocol, port: nil, direction: seed.direction, owner: seed.owner,
            profileID: nil, localGroupID: nil, expiresAt: nil, isEnabled: true, reviewState: .reviewed,
            note: "Added with Hide Connections on the Map."
        )
        Task {
            let application = await applicationName(for: row)
            do {
                controlPlane.ruleChanges.nextChangeName = String(localized: "Hide Connections")
                defer { controlPlane.ruleChanges.nextChangeName = nil }
                _ = try await controlPlane.createManualRule(
                    draft, expectedGeneration: controlPlane.desiredPolicyTuple?.generation ?? 0
                )
                results.post(
                    MonitorHideText.result(
                        application: application, server: ReviewQueue.destinationLabel(row),
                        incoming: row.event.flow.direction == .incoming
                    ),
                    ruleIDs: controlPlane.ruleChanges.plan?.affectedRuleIDs ?? [],
                    offersUndo: true
                )
                requestPresentationRefresh()
            } catch {
                results.post(String(localized: "Rift couldn’t hide these connections. Try again."), tone: .failure)
            }
        }
    }
}
