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

@Test func blockingServersCountsServersAndApps() throws {
    let rows = [
        try listRow("Slack", "a.test"), try listRow("Slack", "b.test"),
        try listRow("Chrome", "c.test"), try listRow("Chrome", "c.test", port: 80), try listRow("Mail", "d.test"),
    ]
    let value = try #require(decision(.deny, servers(listNodes(rows)), rows))
    #expect(value.items.count == 4)
    // Five connections, but four rows are selected and four servers blocked.
    #expect(value.title == "Block 4 servers for 3 apps?")
    #expect(value.message == "Each app will be blocked from the servers you selected.")
    #expect(value.items.allSatisfy { $0.breadth == .thisHost })
    let allow = try #require(decision(.allow, servers(listNodes(rows)), rows))
    #expect(allow.title == "Allow 4 servers for 3 apps?")
    #expect(allow.verb == "Allow")
}

@Test func moreConnectionsDontChangeTheCount() throws {
    let once = [try listRow("Slack", "a.test"), try listRow("Slack", "b.test")]
    let often = once + (1...50).map { try! listRow("Slack", "a.test", age: Double($0)) }
    #expect(decision(.deny, servers(listNodes(once)), once)?.title == "Block 2 servers for Slack?")
    #expect(decision(.deny, servers(listNodes(often)), often)?.title == "Block 2 servers for Slack?")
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
    #expect(value.title == "Block 2 servers for Slack?")
    #expect(value.message == "Slack will be blocked from the servers you selected.")
}

@Test func appsAndServersTogetherSayWhatEachCovers() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test"), try listRow("Mail", "c.test")]
    let nodes = listNodes(rows)
    let slack = try #require(nodes.first { $0.eventIDs.count == 1 })
    let mail = try #require(nodes.first { $0.eventIDs.count == 2 }?.children?.first)
    let value = try #require(decision(.deny, [slack, mail], rows))
    #expect(value.title == "Block 1 app and 1 server?")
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
    #expect(value.title == "Block 1 server for 2 apps?")
}

/// Everything in the list, opened, from the top down.
private func opened(_ nodes: [MonitorHierarchyNode]) -> [MonitorHierarchyNode] {
    nodes.flatMap { [$0] + opened($0.children ?? []) }
}

private func byCountry(_ rows: [MonitorEventRow]) -> [MonitorHierarchyNode] {
    let codes = ["203.0.113.10": "JP", "198.51.100.8": "DE"]
    return listNodes(rows, lens: .country, context: MonitorSearchContext(
        countryCode: { codes[$0.description] }, countryName: { ["JP": "Japan", "DE": "Germany"][$0] }
    ))
}

@Test func aCountryAndItsAppsDecidesTheApps() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test", age: 1)]
    let japan = byCountry(rows)
    let selected = japan + (japan[0].children ?? [])
    #expect(selected.count == 3)
    let value = try #require(decision(.deny, selected, rows))
    #expect(value.title == "Block 2 apps?")
    #expect(value.items.map(\.row.id) == rows.map(\.id))
    #expect(value.leftOut == 1)
    // Every row opened and selected: servers and connections still don't
    // count again under their app.
    let all = try #require(decision(.deny, opened(japan), rows))
    #expect(all.items.count == 2)
    #expect(all.leftOut == 1)
}

@Test func aCountryWithOneOfItsAppsAndAnotherAppDecidesThoseTwo() throws {
    let rows = [
        try listRow("Slack", "a.test"), try listRow("Mail", "b.test", age: 1),
        try listRow("Zoom", "c.test", address: "198.51.100.8", age: 2),
    ]
    let nodes = byCountry(rows)
    let slack = try #require(nodes[0].children?.first)
    let zoom = try #require(nodes[1].children?.first)
    let value = try #require(decision(.deny, [nodes[0], slack, zoom], rows))
    #expect(value.message == "Slack and Zoom won’t be able to connect to any server. "
        + "1 selected row is left out, because no rule can cover it.")
    #expect(value.items.count == 2)
    #expect(value.leftOut == 1)
}

@Test func rowsWaitingForTheirRuleAreCounted() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test", age: 1), try listRow("Zoom", "c.test", age: 2)]
    let nodes = listNodes(rows, coverages: [
        rows[0].id: MonitorRuleCoverage(state: .savedPendingEnforcement),
        rows[1].id: MonitorRuleCoverage(state: .applyFailed),
    ])
    let value = try #require(decision(.deny, nodes, rows))
    #expect(value.title == "Block Zoom?")
    #expect(value.waiting == 2)
    #expect(value.leftOut == 0)
    #expect(value.message.hasSuffix("2 selected rows are left out, because their last rules aren’t applied yet."))
    #expect(decision(.deny, Array(nodes.prefix(2)), rows) == nil)
}

// MARK: The result line

@Test func theResultUsesTheWordsOfTheQuestion() throws {
    let rows = [
        try listRow("Slack", "a.test"), try listRow("Slack", "b.test"), try listRow("Mail", "c.test"),
        try listRow("Mail", "d.test"), try listRow("Mail", "d.test", port: 80), try listRow("Mail", "e.test"),
    ]
    let block = try #require(decision(.deny, servers(listNodes(rows)), rows))
    func message(_ outcomes: [MonitorBulkResult.Outcome], _ decision: MonitorBulkDecision) -> String {
        #expect(outcomes.count == decision.items.count)
        return MonitorBulkResult(outcomes: outcomes).message(for: decision)
    }
    #expect(block.title == "Block 5 servers for 2 apps?")
    #expect(message([.changed, .changed, .changed, .changed, .changed], block) == "5 servers for 2 apps are now blocked.")
    #expect(message([.changed, .alreadyDecided, .changed, .overridden, .overridden], block)
        == "3 of 5 servers are now blocked. Another rule still decides 2 servers.")
    #expect(message([.alreadyDecided, .alreadyDecided, .alreadyDecided, .alreadyDecided, .alreadyDecided], block)
        == "5 servers for 2 apps are already blocked.")
    #expect(message([.failed, .failed, .failed, .failed, .failed], block) == "Nothing changed. Rift couldn’t change 5 servers.")

    let slack = try #require(listNodes(rows).first { $0.eventIDs.contains(rows[0].id) })
    let allow = try #require(decision(.allow, [slack], rows))
    #expect(message([.changed], allow) == "Slack is now allowed.")
    let mail = try #require(servers(listNodes(rows)).first { $0.eventIDs.contains(rows[2].id) })
    let mixed = try #require(decision(.allow, [slack, mail], rows))
    #expect(mixed.title == "Allow 1 app and 1 server?")
    #expect(message([.changed, .onBlocklist], mixed)
        == "1 of 1 apps and 0 of 1 servers are now allowed. A blocklist blocks 1 server. To allow it, select only that row.")
}

@Test func aServerCountsOnceAndOnlyWhenEveryAppIsDecided() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "a.test"), try listRow("Mail", "b.test", age: 1)]
    let block = try #require(decision(.deny, listNodes(rows, lens: .hostname), rows))
    #expect(block.items.count == 3)
    #expect(block.title == "Block 2 servers for 2 apps?")
    #expect(MonitorBulkResult(outcomes: [.changed, .overridden, .changed]).message(for: block)
        == "1 of 2 servers are now blocked. Another rule still decides 1 server.")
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
    #expect(result.result.outcomes == [.changed, .changed, .changed])
    #expect(result.result.isComplete)
    // Slack's rule is flipped rather than added to.
    #expect(result.rules.count == 3)
    #expect(result.rules.allSatisfy { $0.action == .filter(.deny) })
    let undo = try RuleWorkspaceUndoPlan(beforeMutation: before, afterMutation: result.rules, expectedGeneration: 1)
    let restored = try undo.restoring(currentRules: result.rules, currentGeneration: 1, now: listNow)
    #expect(restored.map(\.id) == before.map(\.id))
    #expect(restored.first?.action == .filter(.allow))
    let again = try plan(.deny, block, rules: result.rules)
    #expect(!again.result.hasChanges)
    #expect(again.result.outcomes == [.alreadyDecided, .alreadyDecided, .alreadyDecided])
}

@Test func aRowAnotherRuleDecidesIsTakenBackOut() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test")]
    let allow = try #require(decision(.allow, servers(listNodes(rows)), rows))
    let blocked = try #require(try MonitorRuleScope.target(.thisHost, for: rows[0]))
    let listed = try rule(.deny, blocked, priority: .blocklistDeny, process: .anyProcess, flags: [.sourceManaged])
    let result = try plan(.allow, allow, rules: [listed])
    #expect(result.result.outcomes == [.onBlocklist, .changed])
    #expect(result.rules.count == 2)
    #expect(result.rules.contains(listed))
    #expect(result.result.message(for: allow)
        == "1 of 2 servers are now allowed. A blocklist blocks 1 server. To allow it, select only that row.")
}
