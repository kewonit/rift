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
    #expect(value.message == "Each selected server is blocked on every port, and only for the app that used it.")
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
    let many = try ["a", "b", "c", "d"].map { try listRow($0, "a.test") }
    #expect(decision(.allow, listNodes(many), many)?.message == "These apps will be able to connect to any server.")
}

@Test func oneAppIsNamedInTheQuestion() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Slack", "b.test")]
    let value = try #require(decision(.deny, servers(listNodes(rows)), rows))
    #expect(value.title == "Block 2 servers for Slack?")
    #expect(value.message == "Each selected server is blocked on every port, and only for Slack.")
}

@Test func appsAndServersTogetherSayWhatEachCovers() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test"), try listRow("Mail", "c.test")]
    let nodes = listNodes(rows)
    let slack = try #require(nodes.first { $0.eventIDs.count == 1 })
    let mail = try #require(nodes.first { $0.eventIDs.count == 2 }?.children?.first)
    let value = try #require(decision(.deny, [slack, mail], rows))
    #expect(value.title == "Block 1 app and 1 server?")
    #expect(value.message == "Selected apps are blocked from every server. "
        + "Each selected server is blocked on every port, and only for Mail.")
}

/// The Map's rows cover different amounts, so the question names each.
@Test func theQuestionSaysWhatEachKindOfRowCovers() throws {
    let suffixes = PublicSuffixList("com\n")
    let rows = [
        try listRow("Slack", "wss.slack.com"), try listRow("Slack", "www.example.com", age: 1),
        try listRow("Mail", "imap.example.com", age: 2),
    ]
    func question(_ lens: MonitorLens, _ action: FilterAction = .deny) throws -> MonitorBulkDecision {
        try #require(MonitorBulkDecision(
            action: action, nodes: listNodes(rows, lens: lens), rows: { listMembers($0, rows) },
            name: listAppName, suffixes: suffixes
        ))
    }
    // A server's own row covers that name, not its domain.
    let servers = try question(.hostname)
    #expect(servers.items.allSatisfy { $0.breadth == .thisHost })
    #expect(servers.message == "Each selected server is blocked on every port, and only for the app that used it.")
    // One connection covers its port too.
    let connections = try question(.ungrouped, .allow)
    #expect(connections.items.allSatisfy { $0.breadth == .exactConnection })
    #expect(connections.message
        == "Each selected server is allowed only on the port that was used, and only for the app that used it.")
    let domains = MonitorBulkDecision(
        action: .deny, items: MonitorBulkDecision.items(kind: .domain, rows: Array(rows.suffix(2)), suffixes: suffixes),
        name: listAppName
    )
    #expect(domains?.items.map(\.domain) == ["example.com", "example.com"])
    #expect(domains?.message
        == "Each selected server is blocked with its whole domain, such as example.com, and only for the apps that used it.")
}

@Test func rowsWithNoRuleAreLeftOutAndCounted() throws {
    let context = MonitorSearchContext(countryCode: { _ in "JP" }, countryName: { _ in "Japan" })
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test")]
    let country = listNodes(rows, lens: .country, context: context)
    #expect(decision(.deny, country, rows) == nil)
    let value = try #require(decision(.deny, country + listNodes([rows[0]]), rows))
    #expect(value.items.count == 1)
    #expect(value.leftOut == 1)
    #expect(value.message.hasSuffix("1 selected row is left out, because Rift can’t add a rule for it now."))
}

@Test func rowsWithDifferentReachGetOneSentence() throws {
    let suffixes = PublicSuffixList("com\n")
    let domain = [try listRow("Slack", "wss.example.com")], host = [try listRow("Slack", "a.test", age: 1)]
    let port = [try listRow("Mail", "b.test", age: 2)]
    func items(_ kind: MonitorHierarchyKind, _ rows: [MonitorEventRow]) -> [MonitorBulkDecision.Item] {
        MonitorBulkDecision.items(kind: kind, rows: rows, suffixes: suffixes)
    }
    let all = MonitorBulkDecision(
        action: .deny, items: items(.domain, domain) + items(.hostname, host) + items(.flow, port),
        leftOut: 2, waiting: 1, name: listAppName
    )
    #expect(all?.message == "Each selected server is blocked only for the app that used it, some with the whole domain, "
        + "some on every port, and some only on the port that was used. "
        + "3 selected rows are left out, because Rift can’t add a rule for them now.")
    let two = MonitorBulkDecision(
        action: .allow, items: items(.domain, domain) + items(.hostname, host), name: listAppName
    )
    #expect(two?.message
        == "Each selected server is allowed only for Slack, some with the whole domain and some on every port.")
}

/// The app can still connect to an address whose incoming connections are
/// blocked, so the words don't call it a server.
@Test func incomingConnectionsAreNotCalledServers() throws {
    let rows = [
        try listRow("Slack", nil, port: 7000, direction: .incoming),
        try listRow("Slack", nil, address: "198.51.100.8", port: 7000, age: 1, direction: .incoming),
        try listRow("Slack", "a.test", age: 2),
    ]
    func value(_ action: FilterAction, _ rows: [MonitorEventRow]) throws -> MonitorBulkDecision {
        try #require(MonitorBulkDecision(
            action: action, items: rows.flatMap { MonitorBulkDecision.items(kind: .flow, rows: [$0]) }, name: listAppName
        ))
    }
    let block = try value(.deny, Array(rows.prefix(2)))
    #expect(block.title == "Block incoming connections from 2 addresses for Slack?")
    #expect(block.message == "Each address is blocked only on the port that was used, and only for Slack.")
    #expect(MonitorBulkResult(outcomes: [.changed, .changed]).message(for: block)
        == "Incoming connections from 2 addresses for Slack are now blocked.")
    #expect(MonitorBulkResult(outcomes: [.changed, .failed]).message(for: block)
        == "Incoming connections from 1 of 2 addresses are now blocked. Rift couldn’t change incoming connections from 1 address.")
    let mixed = try value(.allow, rows)
    #expect(mixed.title == "Allow 1 server and incoming connections from 2 addresses for Slack?")
    #expect(mixed.message == "Each selected server is allowed only on the port that was used, and only for Slack. "
        + "Each address is allowed only on the port that was used, and only for Slack.")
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
        + "1 selected row is left out, because Rift can’t add a rule for it now.")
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
    #expect(value.message.hasSuffix("2 selected rows are left out, because Rift can’t add a rule for them now."))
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
        == "1 app is now allowed. A blocklist blocks 1 server. To allow it, select only that row.")
    #expect(message([.onBlocklist, .changed], mixed)
        == "1 server is now allowed. A blocklist blocks 1 app. To allow it, select only that row.")
    #expect(message([.overridden, .overridden], mixed) == "Nothing changed. Another rule still decides 1 app and 1 server.")
}

@Test func aServerCountsOnceAndOnlyWhenEveryAppIsDecided() throws {
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "a.test"), try listRow("Mail", "b.test", age: 1)]
    let block = try #require(decision(.deny, listNodes(rows, lens: .hostname), rows))
    #expect(block.items.count == 3)
    #expect(block.title == "Block 2 servers for 2 apps?")
    #expect(MonitorBulkResult(outcomes: [.changed, .overridden, .changed]).message(for: block)
        == "1 of 2 servers is now blocked. Another rule still decides 1 server.")
    // Blocked for one of its apps, so the server itself isn't blocked yet.
    let shared = try #require(decision(.deny, listNodes(Array(rows.prefix(2)), lens: .hostname), rows))
    #expect(MonitorBulkResult(outcomes: [.changed, .overridden]).message(for: shared)
        == "Only part of this is now blocked. Another rule still decides 1 server.")
}

@Test func hidingConnectionsNamesTheAppAndServer() {
    #expect(MonitorHideText.result(application: "Slack", server: "wss.slack.com", incoming: false)
        == "Slack’s connections to wss.slack.com are hidden from the Map and history. They’re still filtered by your rules.")
    #expect(MonitorHideText.result(application: "Slack", server: "203.0.113.10", incoming: true)
        == "Connections from 203.0.113.10 to Slack are hidden from the Map and history. They’re still filtered by your rules.")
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
    let rows = [try listRow("Slack", "a.test"), try listRow("Mail", "b.test", age: 1)]
    let allow = try #require(decision(.allow, servers(listNodes(rows)), rows))
    let blocked = try #require(try MonitorRuleScope.target(.thisHost, for: rows[0]))
    let listed = try rule(.deny, blocked, priority: .blocklistDeny, process: .anyProcess, flags: [.sourceManaged])
    let result = try plan(.allow, allow, rules: [listed])
    #expect(result.result.outcomes == [.onBlocklist, .changed])
    #expect(result.rules.count == 2)
    #expect(result.rules.contains(listed))
    #expect(result.result.message(for: allow)
        == "1 of 2 servers is now allowed. A blocklist blocks 1 server. To allow it, select only that row.")
}

@Test func severalRowsCanBeDecidedOnlyWhenOneOfThemCanHaveARule() throws {
    let rows = [
        try listRow("Slack", "a.test", address: "203.0.113.10"),
        try listRow("Mail", "b.test", address: "198.51.100.10"),
    ]
    let context = MonitorSearchContext(countryCode: { $0.description.hasPrefix("203") ? "JP" : "DE" })
    let countries = listNodes(rows, lens: .country, context: context)
    #expect(countries.count == 2)
    func canDecide(_ nodes: [MonitorHierarchyNode]) -> Bool {
        MonitorBulkDecision.canDecide(nodes) { listMembers($0, rows) }
    }
    // One country opens the scope chooser. No rule stands for two.
    #expect(canDecide([countries[0]]))
    #expect(!canDecide(countries))
    #expect(decision(.deny, countries, rows) == nil)
    // An app next to a country still can.
    let apps = listNodes(rows)
    #expect(canDecide(apps))
    #expect(canDecide([countries[0], apps[0]]))
    #expect(!canDecide([]))
}
