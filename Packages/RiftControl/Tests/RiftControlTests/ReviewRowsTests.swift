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
    #expect(rows.map(\.server) == ["2 servers", "feeds.test", "ads.test", "sync.test"].map { $0.contains(" ") ? $0 : DisplaySanitizer.plainText($0) })
    #expect(rows.map(\.times) == [3, 1, 1, 1])
    #expect(rows.map(\.outcome.title) == [
        "Allowed, no rule", "Allowed, no rule", "Allowed, nobody answered", "Blocked, nobody answered",
    ])
    // Only an app with several servers opens.
    #expect(rows.map { $0.children?.count } == [2, nil, nil, nil])
    #expect(rows[0].children?.first?.times == 2)
    #expect(Set(rows.flatMap { [$0.id] + ($0.children ?? []).map(\.id) }).count == 6)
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
    #expect(decision.connectionCount == 4)
    let apps = try #require(ReviewRows.decision(.allow, for: Array(rows.prefix(2))))
    var result = MonitorBulkResult()
    result.changed = 2
    #expect(result.message(for: apps) == "2 apps are now allowed.")
}

@Test func notNowHidesOneServerAndLeavesTheRest() throws {
    let connections = try sample()
    let rows = ReviewRows.build(queue(connections))
    let server = try #require(rows[0].children?.last)
    let left = ReviewRows.build(queue(connections, dismissed: [server.dismissalKey: listNow]))
    #expect(left[0].children == nil)
    #expect(left[0].server == DisplaySanitizer.plainText("imap.test"))
    // An unanswered alert comes back once it goes unanswered again.
    let alert = try #require(rows.last)
    #expect(queue(connections, dismissed: [alert.dismissalKey: listNow]).unanswered.count == 1)
    let again = connections + [try listRow("Sync", "sync.test", age: -5, action: .deny, reason: .promptDeadlineFallback)]
    #expect(queue(again, dismissed: [alert.dismissalKey: listNow]).unanswered.count == 2)
}
