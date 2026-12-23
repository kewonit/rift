import Foundation
import RiftCore
import Testing
@testable import RiftControl

private func decision(
    _ action: FilterAction = .deny,
    _ nodes: [MonitorHierarchyNode],
    _ rows: [MonitorEventRow]
) -> MonitorBulkDecision? {
    MonitorBulkDecision(action: action, nodes: nodes, rows: { listMembers($0, rows) }, name: listAppName)
}

private func servers(_ nodes: [MonitorHierarchyNode]) -> [MonitorHierarchyNode] {
    nodes.flatMap { $0.children ?? [] }
}

@Test func blockingServersAsksWithConnectionsAndApps() throws {
    let rows = [
        try listRow("Slack", "a.test"), try listRow("Slack", "b.test"),
        try listRow("Chrome", "c.test"), try listRow("Chrome", "c.test", port: 80), try listRow("Mail", "d.test"),
    ]
    let value = try #require(decision(.deny, servers(listNodes(rows)), rows))
    #expect(value.items.count == 4)
    #expect(value.title == "Block 5 connections from 3 apps?")
    #expect(value.message == "Each app will be blocked from the servers you selected.")
    #expect(value.items.allSatisfy { $0.breadth == .thisHost })
    let allow = try #require(decision(.allow, servers(listNodes(rows)), rows))
    #expect(allow.title == "Allow 5 connections from 3 apps?")
    #expect(allow.verb == "Allow")
}

@Test func blockingAppsNamesThemAndSaysTheyLoseEveryServer() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Slack", "b.test"), try listRow("Mail", "c.test", age: 1)]
    let value = try #require(decision(.deny, listNodes(rows), rows))
    #expect(value.title == "Block 2 apps?")
    #expect(value.message == "Slack and Mail won’t be able to connect to any server.")
    #expect(value.isAppWide)
    let many = try ["a", "b", "c", "d"].map { try listRow($0, "a.test") }
    #expect(decision(.allow, listNodes(many), many)?.message == "These apps will be able to connect to any server.")
}

@Test func oneAppIsNamedInTheQuestion() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Slack", "b.test")]
    let value = try #require(decision(.deny, servers(listNodes(rows)), rows))
    #expect(value.title == "Block 2 connections from Slack?")
    #expect(value.message == "Slack will be blocked from the servers you selected.")
}

@Test func appsAndServersTogetherSayWhatEachCovers() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test"), try listRow("Mail", "c.test")]
    let nodes = listNodes(rows)
    let slack = try #require(nodes.first { $0.eventIDs.count == 1 })
    let mail = try #require(nodes.first { $0.eventIDs.count == 2 }?.children?.first)
    let value = try #require(decision(.deny, [slack, mail], rows))
    #expect(value.title == "Block 2 connections from 2 apps?")
    #expect(value.message.hasPrefix("Selected apps are blocked from every server."))
}

@Test func rowsWithNoRuleAreLeftOutAndCounted() throws {
    let context = MonitorSearchContext(countryCode: { _ in "JP" }, countryName: { _ in "Japan" })
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test")]
    let country = listNodes(rows, lens: .country, context: context)
    #expect(decision(.deny, country, rows) == nil)
    let value = try #require(decision(.deny, country + listNodes([rows[0]]), rows))
    #expect(value.items.count == 1)
    #expect(value.leftOut == 1)
    #expect(value.message.hasSuffix("1 selected row is left out, because no rule can cover it."))
}

@Test func aServerSeveralAppsUsedGetsARuleForEachApp() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "a.test")]
    let value = try #require(decision(.deny, listNodes(rows, lens: .hostname), rows))
    #expect(value.items.count == 2)
    #expect(value.title == "Block 2 connections from 2 apps?")
}

// MARK: The result line

@Test func theResultSaysWhatChangedAndWhatDidnt() throws {
    let rows = [
        try listRow("Slack", "a.test"), try listRow("Slack", "b.test"), try listRow("Mail", "c.test"),
        try listRow("Mail", "d.test"), try listRow("Mail", "e.test"),
    ]
    let block = try #require(decision(.deny, servers(listNodes(rows)), rows))
    var result = MonitorBulkResult()
    result.changed = 5
    #expect(result.message(for: block) == "5 connections from 2 apps are now blocked.")
    result.changed = 2
    result.alreadyDecided = 1
    result.overridden = 2
    #expect(!result.isComplete)
    #expect(result.message(for: block) == "3 of 5 are now blocked. Another rule still decides 2.")
    result = MonitorBulkResult()
    result.alreadyDecided = 5
    #expect(result.message(for: block) == "These are already blocked.")
    result = MonitorBulkResult()
    result.failed = 5
    #expect(result.message(for: block) == "Nothing changed. Rift couldn’t change 5.")
    let allow = try #require(decision(.allow, listNodes([rows[0]]), rows))
    result = MonitorBulkResult()
    result.changed = 1
    #expect(result.message(for: allow) == "Slack is now allowed.")
}

// MARK: Making the rules

private let lineage = UUID()

private func rule(
    _ action: FilterAction,
    _ target: MonitorRuleTarget,
    priority: RulePriority = .normal,
    process: ProcessCondition? = nil,
    flags: RuleFlags = []
) throws -> Rule {
    try Rule(
        id: UUID(), lineageID: lineage, revision: 1, action: .filter(action), priority: priority,
        process: process ?? target.process, destination: target.destination, transportProtocol: target.transport,
        port: target.port, direction: target.direction, owner: target.owner, flags: flags,
        source: priority == .blocklistDeny ? .blocklist(sourceID: UUID()) : .manual,
        createdAt: listNow, modifiedAt: listNow
    )
}

private func plan(
    _ action: FilterAction,
    _ decision: MonitorBulkDecision,
    rules: [Rule]
) throws -> MonitorRuleBatch.Plan {
    try MonitorRuleBatch.plan(
        action: action,
        requests: try decision.items.map {
            .init(target: try #require(try MonitorRuleScope.target($0.breadth, for: $0.row)), flow: $0.row.event.flow)
        },
        configuration: PolicyConfigurationDraft(
            lineageID: lineage, authorizedUID: 501, operationMode: .silentAllow,
            activeProfileID: nil, enabledLocalGroupIDs: [], rules: rules
        ),
        now: listNow
    ) { try rule(action, $0) }
}

@Test func severalRowsAreOneChangeThatOneUndoReverses() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test"), try listRow("Zoom", "c.test")]
    let block = try #require(decision(.deny, listNodes(rows), rows))
    let slack = try #require(try MonitorRuleScope.target(.allDestinations, for: rows[0]))
    let before = [try rule(.allow, slack)]
    let result = try plan(.deny, block, rules: before)
    #expect(result.result.changed == 3)
    #expect(result.result.isComplete)
    // Slack's rule is flipped rather than added to.
    #expect(result.rules.count == 3)
    #expect(result.rules.allSatisfy { $0.action == .filter(.deny) })
    let undo = try RuleWorkspaceUndoPlan(beforeMutation: before, afterMutation: result.rules, expectedGeneration: 1)
    let restored = try undo.restoring(currentRules: result.rules, currentGeneration: 1, now: listNow)
    #expect(restored.map(\.id) == before.map(\.id))
    #expect(restored.first?.action == .filter(.allow))
    let again = try plan(.deny, block, rules: result.rules)
    #expect(again.result.changed == 0)
    #expect(again.result.alreadyDecided == 3)
}

@Test func aRowAnotherRuleDecidesIsTakenBackOut() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test")]
    let allow = try #require(decision(.allow, servers(listNodes(rows)), rows))
    let blocked = try #require(try MonitorRuleScope.target(.thisHost, for: rows[0]))
    let listed = try rule(.deny, blocked, priority: .blocklistDeny, process: .anyProcess, flags: [.sourceManaged])
    let result = try plan(.allow, allow, rules: [listed])
    #expect(result.result.changed == 1)
    #expect(result.result.onBlocklist == 1)
    #expect(result.rules.count == 2)
    #expect(result.rules.contains(listed))
    #expect(result.result.message(for: allow)
        == "1 of 2 are now allowed. A blocklist blocks 1. To allow them, select one at a time.")
}
