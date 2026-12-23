import Foundation
import RiftCore
import Testing
@testable import RiftControl

private func next(_ id: String, _ query: MonitorQueryState, in rows: [MonitorEventRow]) -> MonitorShowRequest {
    let displayed = query.apply(to: rows, now: listNow)
    return .next(
        eventID: id, query: query, displayed: displayed,
        hierarchy: MonitorHierarchyBuilder.build(displayed, lens: query.lens, coverages: [:])
    )
}

@Test func aListedConnectionIsSelectedAndKeepsTheFilters() throws {
    let row = try listRow("Slack", "a.test")
    let query = MonitorQueryState(search: "slack", time: .tenMinutes)
    guard case let .select(id) = next(row.id, query, in: [row]) else { Issue.record("Not selected"); return }
    #expect(MonitorHierarchyBuilder.node(
        forEventID: row.id, in: listNodes([row])
    )?.id == id)
}

@Test func aConnectionOutsideTheTimeRangeOrFiltersIsFound() throws {
    let old = try listRow("Mail", "imap.test", age: 3 * 86_400)
    let recent = try listRow("Slack", "a.test")
    var blocked = MonitorQueryState(lens: .domain, decision: .denied, time: .tenMinutes)
    blocked.newToday = true
    blocked.country = "JP"
    var fromNow = MonitorQueryState(time: .day)
    fromNow.startFromNow(listNow)
    for query in [MonitorQueryState(time: .tenMinutes), MonitorQueryState(search: "slack", time: .all), blocked, fromNow] {
        guard case let .load(open) = next(old.id, query, in: [old, recent]) else { Issue.record("Gave up"); continue }
        #expect(open.time == .all)
        #expect(open.lens == query.lens)
        guard case .select = next(old.id, open, in: [old, recent]) else { Issue.record("Not found"); continue }
    }
}

@Test func aConnectionThatIsGoneIsMissingAfterOneWiderLoad() throws {
    let row = try listRow("Slack", "a.test")
    guard case let .load(open) = next("gone", MonitorQueryState(time: .tenMinutes), in: [row]) else {
        Issue.record("Didn't look in all history"); return
    }
    #expect(next("gone", open, in: [row]) == .missing)
}
