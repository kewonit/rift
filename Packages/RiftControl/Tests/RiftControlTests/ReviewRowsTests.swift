import Foundation
import RiftCore
import Testing
@testable import RiftControl

private func queue(_ rows: [MonitorEventRow], dismissed: [String: Date] = [:]) -> ReviewQueue {
    ReviewQueue.build(rows: rows, stillUndecided: Set(ReviewQueue.candidates(in: rows).map(\.id)), dismissed: dismissed)
}

private func sample() throws -> [MonitorEventRow] {
    [
        try listRow("Mail", "imap.test", age: 10, reason: .unmatchedModeFallback),
        try listRow("Mail", "imap.test", age: 20, reason: .unmatchedModeFallback),
        try listRow("Mail", "smtp.test", age: 30, reason: .unmatchedModeFallback),
        try listRow("News", "feeds.test", age: 40, reason: .unmatchedModeFallback),
        try listRow("Mail", "ads.test", age: 50, reason: .promptDeadlineFallback),
        try listRow("Sync", "sync.test", age: 60, action: .deny, reason: .promptDeadlineFallback),
    ]
}

@Test func reviewListsAppsAndUnansweredServersNewestFirst() throws {
    let rows = ReviewRows.build(queue(try sample()), names: [try listApp("Mail"): "Apple Mail"])
    #expect(rows.map(\.app) == ["Apple Mail", "News", "Apple Mail", "Sync"].map { DisplaySanitizer.plainText($0) })
    // An app shows a count, even for one server, and a server shows its name.
    #expect(rows.map(\.server) == ["2 servers", "1 server", DisplaySanitizer.plainText("ads.test"), DisplaySanitizer.plainText("sync.test")])
    #expect(rows.map(\.times) == [3, 1, 1, 1])
    #expect(rows.map(\.outcome.title) == [
        "Allowed, no rule", "Allowed, no rule", "Allowed, nobody answered", "Blocked, nobody answered",
    ])
    // Every app opens to its servers.
    #expect(rows.map { $0.children?.count } == [2, 1, nil, nil])
    #expect(rows[1].children?.first?.server == DisplaySanitizer.plainText("feeds.test"))
    #expect(rows[0].children?.first?.times == 2)
    #expect(Set(rows.flatMap { [$0.id] + ($0.children ?? []).map(\.id) }).count == 7)
}

@Test func theCountsTooltipNamesTheServers() throws {
    let rows = ReviewRows.build(queue(try sample()))
    let servers = try #require(rows[0].children)
    #expect(rows[0].serverHelp == servers.map(\.server).joined(separator: "\n"))
    #expect(rows[1].serverHelp == DisplaySanitizer.plainText("feeds.test"))
    #expect(rows[2].serverHelp == rows[2].server)
    let many = ReviewRows.build(queue(try (0..<25).map {
        try listRow("Mail", "s\($0).test", age: Double($0), reason: .unmatchedModeFallback)
    }))
    #expect(many[0].serverHelp.split(separator: "\n").count == 21)
    #expect(many[0].serverHelp.hasSuffix("\nand 5 more"))
    // Copying an app copies its servers, not the count.
    #expect(ReviewRows.copyText([rows[1], rows[2]])
        == "\(rows[1].app) → \(rows[1].serverHelp)\n\(rows[2].app) → \(rows[2].server)")
}

@Test func theNextRowIsSelectedAfterADecision() throws {
    let rows = ReviewRows.build(queue(try sample()))
    #expect(ReviewRows.selection(afterDeciding: [rows[0].id], in: rows) == rows[1].id)
    // Rows 0 and 2 are both Mail. A rule for the app decides both, and Not
    // Now hides only the one that was selected.
    #expect(ReviewRows.selection(afterDeciding: [rows[0].id, rows[1].id], in: rows) == rows[3].id)
    #expect(ReviewRows.selection(afterDeciding: [rows[0].id, rows[1].id], in: rows, addsRules: false) == rows[2].id)
    // Nothing below, so the last row left above.
    #expect(ReviewRows.selection(afterDeciding: [rows[3].id], in: rows) == rows[2].id)
    #expect(ReviewRows.selection(afterDeciding: Set(rows.map(\.id)), in: rows) == nil)
    #expect(ReviewRows.selection(afterDeciding: [], in: rows) == nil)
}

@Test func decidingAServerSelectsTheNextServerThenTheNextApp() throws {
    let rows = ReviewRows.build(queue(try sample()))
    let servers = try #require(rows[0].children)
    #expect(ReviewRows.selection(afterDeciding: [servers[0].id], in: rows) == servers[1].id)
    #expect(ReviewRows.selection(afterDeciding: [servers[1].id], in: rows) == rows[1].id)
    #expect(ReviewRows.selection(afterDeciding: Set(servers.map(\.id)), in: rows) == rows[1].id)
}

@Test func reviewDecidesTheWholeAppOrOneServer() throws {
    let rows = ReviewRows.build(queue(try sample()))
    let selected = ReviewRows.rows(withIDs: Set([rows[0].id, rows[3].id] + (rows[0].children ?? []).map(\.id)), in: rows)
    #expect(selected.map(\.id) == [rows[0].id, rows[3].id])
    let decision = try #require(ReviewRows.decision(.deny, for: selected))
    #expect(decision.items.map(\.breadth) == [.allDestinations, .thisHost])
    // Mail connected three times, and still counts as one app.
    #expect(decision.title == "Block 1 app and 1 server?")
    let apps = try #require(ReviewRows.decision(.allow, for: Array(rows.prefix(2))))
    #expect(MonitorBulkResult(outcomes: [.changed, .changed]).message(for: apps) == "2 apps are now allowed.")
}

@Test func anIncomingConnectionDoesntStopAnAppFromBeingDecided() throws {
    let rows = ReviewRows.build(queue([
        try listRow("Slack", nil, port: 7000, reason: .unmatchedModeFallback, direction: .incoming),
        try listRow("Slack", "a.test", address: "198.51.100.8", age: 1, reason: .unmatchedModeFallback),
    ]))
    #expect(rows.count == 1)
    #expect(rows[0].connections.first?.event.flow.direction == .incoming)
    let target = try #require(ReviewRows.target(for: rows[0]))
    #expect(target.breadth == .allDestinations)
    #expect(target.connection.event.flow.direction == .outgoing)
    #expect(ReviewRows.decision(.deny, for: rows)?.title == "Block \(rows[0].app)?")
}

@Test func anAppWithOnlyIncomingConnectionsIsDecidedByAddress() throws {
    let rows = ReviewRows.build(queue([
        try listRow("Slack", nil, port: 7000, reason: .unmatchedModeFallback, direction: .incoming),
        try listRow("Slack", nil, address: "198.51.100.8", port: 7000, age: 1, reason: .unmatchedModeFallback, direction: .incoming),
    ]))
    #expect(rows.count == 1)
    #expect(ReviewRows.target(for: rows[0]) == nil)
    let decision = try #require(ReviewRows.decision(.deny, for: rows))
    #expect(decision.items.map(\.breadth) == [.exactConnection, .exactConnection])
    #expect(decision.title == "Block incoming connections from 2 addresses for \(rows[0].app)?")
    #expect(decision.leftOut == 0)
}

@Test func notNowHidesOneServerAndLeavesTheRest() throws {
    let connections = try sample()
    let rows = ReviewRows.build(queue(connections))
    let server = try #require(rows[0].children?.last)
    let left = ReviewRows.build(queue(connections, dismissed: [server.dismissalKey: listNow]))
    #expect(left[0].children?.map(\.server) == [DisplaySanitizer.plainText("imap.test")])
    #expect(left[0].server == "1 server")
    // An unanswered alert comes back once it goes unanswered again.
    let alert = try #require(rows.last)
    #expect(queue(connections, dismissed: [alert.dismissalKey: listNow]).unanswered.count == 1)
    let again = connections + [try listRow("Sync", "sync.test", age: -5, action: .deny, reason: .promptDeadlineFallback)]
    #expect(queue(again, dismissed: [alert.dismissalKey: listNow]).unanswered.count == 2)
}

@Test func hidingAnUnansweredAlertLeavesTheServerListed() throws {
    let connections = [
        try listRow("Mail", "imap.test", age: 10, reason: .unmatchedModeFallback),
        try listRow("Mail", "imap.test", age: 20, reason: .promptDeadlineFallback),
    ]
    let rows = ReviewRows.build(queue(connections))
    #expect(rows.map(\.kind) == [.app, .unanswered])
    let withoutAlert = queue(connections, dismissed: [rows[1].dismissalKey: listNow])
    #expect(withoutAlert.apps.count == 1 && withoutAlert.unanswered.isEmpty)
    // Hiding the server hides both.
    let server = try #require(rows[0].children?.first)
    #expect(queue(connections, dismissed: [server.dismissalKey: listNow]).isEmpty)
    // Hiding the app leaves its alert, as the result line says.
    let withoutApp = queue(connections, dismissed: [rows[0].dismissalKey: listNow])
    #expect(withoutApp.apps.isEmpty && withoutApp.unanswered.count == 1)
}

/// Three servers with a domain and one without.
private let suffixes = PublicSuffixList("com\n")

private func domainSample() throws -> [ReviewRow] {
    ReviewRows.build(queue([
        try listRow("News", "www.nikkei.com", reason: .promptDeadlineFallback),
        try listRow("Mail", "imap.example.com", age: 1, reason: .promptDeadlineFallback),
        try listRow("Mail", "smtp.example.com", age: 2, reason: .promptDeadlineFallback),
        try listRow("Sync", nil, age: 3, reason: .promptDeadlineFallback),
        try listRow("Slack", "wss.slack.com", age: 4, reason: .unmatchedModeFallback),
    ]))
}

@Test func theQuestionSaysAServerIsDecidedWithItsWholeDomain() throws {
    let rows = try domainSample()
    func message(_ action: FilterAction, _ rows: [ReviewRow]) throws -> String {
        try #require(ReviewRows.decision(action, for: rows, suffixes: suffixes)).message
    }
    #expect(try message(.deny, [rows[0], rows[1]])
        == "Each selected server is blocked with its whole domain, such as nikkei.com, and only for the app that used it.")
    #expect(try message(.allow, [rows[1], rows[0]])
        == "Each selected server is allowed with its whole domain, such as example.com, and only for the app that used it.")
    #expect(try message(.deny, [rows[1], rows[2]])
        == "Each selected server is blocked with its whole domain, such as example.com, and only for \(rows[1].app).")
    // An app and a server: one sentence for each.
    #expect(try message(.deny, [rows[4], rows[0]])
        == "Selected apps are blocked from every server. Each selected server is blocked with its whole domain, "
        + "such as nikkei.com, and only for \(rows[0].app).")
    #expect(try message(.allow, [rows[4], rows[0]]).hasPrefix("Selected apps are allowed to connect to every server. Each selected server is allowed"))
    // An address has no domain.
    #expect(try message(.deny, [rows[0], rows[1], rows[3]])
        == "Each selected server is blocked only for the app that used it, some with the whole domain and some on every port.")
}

@Test func serversOfOneDomainCountAsTheRowsSelected() throws {
    let rows = ReviewRows.build(queue([
        try listRow("Mail", "imap.example.com", reason: .unmatchedModeFallback),
        try listRow("Mail", "smtp.example.com", age: 1, reason: .unmatchedModeFallback),
        try listRow("Mail", "www.example.com", age: 2, reason: .unmatchedModeFallback),
    ]))
    let servers = try #require(rows[0].children)
    #expect(ReviewRows.decision(.deny, for: Array(servers.prefix(2)))?.title == "Block 2 servers for \(rows[0].app)?")
}

@Test func notNowSaysWhatBringsEachRowBack() throws {
    let rows = ReviewRows.build(queue(try sample()))
    let app = rows[0], alert = rows[2], server = try #require(rows[0].children?.first)
    #expect(ReviewNotNow.message(for: [app]) == "\(app.app)’s connections with no rule are hidden until it connects to a new server.")
    #expect(ReviewNotNow.message(for: [server]) == "\(server.server) is hidden from Review for \(server.app).")
    #expect(ReviewNotNow.message(for: [alert]) == "\(alert.app)’s unanswered alerts for \(alert.server) are hidden until there’s a new one.")
    #expect(ReviewNotNow.message(for: [app, rows[1]]) == "2 rows are hidden from Review.")
    #expect(ReviewNotNow.message(for: [app, alert, rows[3]]) == "3 rows are hidden from Review.")
    #expect(ReviewNotNow.help(for: [app]) == "Hide this row until the app connects to a new server (N)")
    #expect(ReviewNotNow.help(for: [server]) == "Hide this server for this app (N)")
    #expect(ReviewNotNow.help(for: [alert]) == "Hide this row until another alert for the server goes unanswered (N)")
    #expect(ReviewNotNow.help(for: [app, alert]) == "Hide the selected rows (N)")
    #expect(ReviewNotNow.help(for: []) == "Hide the selected rows (N)")
}

@Test func anEmptyPageAfterNotNowDoesntClaimEveryAppHasARule() {
    #expect(ReviewNotNow.emptyMessage(hidesRows: false, isWatching: false) == "Every app that connected has a rule.")
    #expect(ReviewNotNow.emptyMessage(hidesRows: true, isWatching: false) == "You chose Not Now for everything that’s left.")
    #expect(ReviewNotNow.emptyMessage(hidesRows: true, isWatching: true)
        == "You chose Not Now for everything that’s left. To be asked about new connections, switch to Ask Me.")
}

@Test func theNextRowFollowsTheOrderOfTheTable() throws {
    let built = ReviewRows.build(queue(try sample()))
    let rows = ReviewRows.sorted(built, by: [KeyPathComparator(\ReviewRow.server, order: .forward)])
    #expect(rows.map(\.id) != built.map(\.id))
    #expect(Set(rows.map(\.id)) == Set(built.map(\.id)))
    for (row, next) in zip(rows, rows.dropFirst()) {
        #expect(ReviewRows.selection(afterDeciding: [row.id], in: rows, addsRules: false) == next.id)
    }
    // Servers under an app follow it too.
    let mail = try #require(rows.first { $0.children?.count == 2 }?.children)
    #expect(mail.map(\.server) == ["imap.test", "smtp.test"].map { DisplaySanitizer.plainText($0) })
    let reversed = ReviewRows.sorted(built, by: [KeyPathComparator(\ReviewRow.server, order: .reverse)])
    let servers = try #require(reversed.first { $0.children?.count == 2 }?.children)
    #expect(servers.map(\.id) == mail.reversed().map(\.id))
    #expect(ReviewRows.selection(afterDeciding: [servers[0].id], in: reversed) == servers[1].id)
}
