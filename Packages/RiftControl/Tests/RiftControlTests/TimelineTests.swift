import Foundation
import RiftCore
import RiftIPC
import Testing
@testable import RiftControl

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US_POSIX")
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func time(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0, month: Int = 8) -> Date {
    utc.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
}

private func grid(_ filter: MonitorTimeFilter, now: Date, calendar: Calendar = utc) throws -> TimelineGrid {
    try #require(MonitorQueryState(time: filter).timelineGrid(now: now, calendar: calendar))
}

@Test func timelineSlotsStartAtRoundTimesAndKeepTheirPlaceAsTimePasses() throws {
    let first = try grid(.tenMinutes, now: time(11, 16, 10, 7))
    #expect(first.edges.first == time(11, 16))
    #expect(first.edges.last == time(11, 16, 10, 30))
    #expect(first.count == 21)
    #expect(try grid(.tenMinutes, now: time(11, 16, 10, 29)).edges == first.edges)
    let next = try grid(.tenMinutes, now: time(11, 16, 10, 31))
    #expect(next.edges.first == time(11, 16, 0, 30))
    #expect(next.count == 21)
}

@Test func everyRangeHasSlotsThatCoverItAndFitTheChart() throws {
    let now = time(20, 14, 37, 12)
    for filter in MonitorTimeFilter.allCases {
        let query = MonitorQueryState(time: filter)
        let grid = try #require(query.timelineGrid(now: now, earliest: time(1, 3), calendar: utc))
        #expect(grid.edges[0] <= grid.start && grid.edges[1] > grid.start, "\(filter)")
        #expect(grid.edges[grid.count] >= grid.end && grid.edges[grid.count - 1] < grid.end, "\(filter)")
        #expect((12...62).contains(grid.count), "\(filter): \(grid.count)")
    }
    let years = try #require(MonitorQueryState(time: .all).timelineGrid(
        now: now, earliest: now.addingTimeInterval(-3 * 365 * 86_400), calendar: utc
    ))
    #expect((12...62).contains(years.count))
}

@Test func timelineSlotsFollowTheCalendarAcrossAClockChange() throws {
    var calendar = utc
    calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12)))
    let grid = try grid(.week, now: noon, calendar: calendar)
    let midnights = grid.edges.filter { calendar.startOfDay(for: $0) == $0 }
    #expect(midnights.count == 2)
    #expect(grid.count == 7)
    let days = try #require(MonitorQueryState(time: .thirtyDays).timelineGrid(now: noon, calendar: calendar))
    #expect(days.edges.allSatisfy { calendar.startOfDay(for: $0) == $0 })
}

@Test func aPointOnTheChartSnapsToItsSlot() throws {
    let grid = try grid(.tenMinutes, now: time(11, 16, 10, 7))
    #expect(grid.slot(at: 0) == 0)
    #expect(grid.slot(at: 0.999 / 21) == 0)
    #expect(grid.slot(at: 1.001 / 21) == 1)
    #expect(grid.slot(at: 1) == 20)
    #expect(grid.slot(at: -3) == 0 && grid.slot(at: 9) == 20 && grid.slot(at: .nan) == 0)
    #expect(grid.slot(containing: time(11, 16, 4, 29)) == 8)
    #expect(grid.slot(containing: time(11, 16, 4, 30)) == 9)
    #expect(grid.slot(containing: time(11, 15, 59, 59)) == nil)
    #expect(grid.slot(containing: time(11, 16, 10, 30)) == nil)
}

@Test func aDragSelectsWholeSlotsInEitherDirection() throws {
    let grid = try grid(.tenMinutes, now: time(11, 16, 10, 7))
    let click = TimelineSelection(slot: 8)
    #expect(click.slots == 8...8)
    #expect(click.extended(to: 11).slots == 8...11)
    #expect(click.extended(to: 3).slots == 3...8)
    #expect(grid.interval(of: 8...11) == time(11, 16, 4)..<time(11, 16, 6))
    // The slots at the ends stop where the range does.
    #expect(try #require(grid.interval(of: 0...20)).lowerBound == time(11, 16, 0, 7))
    #expect(try #require(grid.interval(of: 0...20)).upperBound < time(11, 16, 10, 8))
    #expect(grid.interval(of: 5...21) == nil)
}

@Test func arrowKeysMoveAndExtendTheSelectionAndStopAtTheEnds() throws {
    let grid = try grid(.tenMinutes, now: time(11, 16, 10, 7))
    let last = TimelineSelection(slot: 20)
    #expect(last.moved(by: 1, in: grid).slots == 20...20)
    #expect(last.moved(by: -1, in: grid).slots == 19...19)
    let extended = last.extended(by: -3, in: grid)
    #expect(extended.slots == 17...20)
    #expect(extended.extended(by: 1, in: grid).slots == 18...20)
    #expect(extended.moved(by: -1, in: grid).slots == 16...16)
    #expect(extended.extended(by: -99, in: grid).slots == 0...20)
}

@Test func selectingPartOfALiveRangePausesItUntilTheSelectionIsCleared() throws {
    let now = time(11, 16, 10, 7)
    var query = MonitorQueryState(time: .tenMinutes)
    let grid = try #require(query.timelineGrid(now: now, calendar: utc))
    let selection = TimelineSelection(slot: 8).extended(to: 9)
    query.select(selection, in: grid, now: now, calendar: utc)
    #expect(query.pausedAt == now)
    #expect(!query.isLiveTimeRange && query.isViewingPast)

    let later = now.addingTimeInterval(1_800)
    #expect(query.timelineGrid(now: later, calendar: utc) == grid)
    let window = try #require(query.effectiveTimeWindow(now: later, calendar: utc))
    #expect(window.contains(time(11, 16, 4)) && window.contains(time(11, 16, 4, 59)))
    #expect(!window.contains(time(11, 16, 5)) && !window.contains(time(11, 16, 3, 59)))
    let range = try #require(query.selectedTimeRange)
    #expect(TimelineSelection(range, in: grid)?.slots == selection.slots)

    // A second selection keeps the range where it is.
    query.select(TimelineSelection(slot: 2), in: grid, now: later, calendar: utc)
    #expect(query.pausedAt == now)
    query.select(nil, in: grid, now: later, calendar: utc)
    #expect(query.pausedAt == nil && query.selectedTimeRange == nil && query.isLiveTimeRange)
}

@Test func selectingPartOfAPastRangeStaysThereWhenCleared() throws {
    let now = time(11, 16, 10, 7)
    var query = MonitorQueryState(time: .day)
    query.navigateTime(.previous, now: now, calendar: utc)
    let grid = try #require(query.timelineGrid(now: now, calendar: utc))
    #expect(grid.count == 24)
    query.select(TimelineSelection(slot: 23), in: grid, now: now, calendar: utc)
    #expect(query.pausedAt == nil)
    #expect(try #require(query.effectiveTimeWindow(now: now, calendar: utc)).contains(time(10, 23, 59, 59)))
    query.select(nil, in: grid, now: now, calendar: utc)
    #expect(query.selectedTimeRange == nil && query.isViewingPast)
    query.showNow()
    #expect(query.isLiveTimeRange)
}

@Test func pausingAllHistoryKeepsLaterConnectionsOut() throws {
    let now = time(11, 16, 10, 7)
    var query = MonitorQueryState(time: .all)
    let grid = try #require(query.timelineGrid(now: now, earliest: time(1, 3), calendar: utc))
    query.select(TimelineSelection(slot: grid.count - 1), in: grid, now: now, calendar: utc)
    let window = try #require(query.baseTimeWindow(now: now.addingTimeInterval(60), calendar: utc))
    #expect(window.contains(now) && !window.contains(now.addingTimeInterval(1)))
    #expect(query.timelineGrid(now: now.addingTimeInterval(86_400), earliest: time(1, 3), calendar: utc) == grid)
}

@Test func goingBackFromAPausedRangeStartsAtTheTimeShown() throws {
    let now = time(11, 16, 10)
    var query = MonitorQueryState(time: .tenMinutes)
    let grid = try #require(query.timelineGrid(now: now, calendar: utc))
    query.select(TimelineSelection(slot: 1), in: grid, now: now, calendar: utc)
    query.navigateTime(.previous, now: now.addingTimeInterval(300), calendar: utc)
    #expect(query.pausedAt == nil && query.selectedTimeRange == nil)
    #expect(query.timeAnchor == now.addingTimeInterval(-1_200))
}

@Test func timelineLabelsAreRoundTimesThatFit() throws {
    let tenMinutes = try grid(.tenMinutes, now: time(11, 16, 10, 7))
    #expect(tenMinutes.ticks(limit: 12, calendar: utc).map(\.date).first == time(11, 16))
    #expect(tenMinutes.ticks(limit: 12, calendar: utc).count == 11)
    #expect(tenMinutes.ticks(limit: 4, calendar: utc).map(\.date) == [time(11, 16), time(11, 16, 5), time(11, 16, 10)])
    #expect(tenMinutes.ticks(limit: 0, calendar: utc).isEmpty)

    let day = try grid(.day, now: time(11, 16, 10))
    #expect(day.ticks(limit: 6, calendar: utc).map(\.date) == [0, 3, 6, 9, 12, 15].map { time(11, $0) })
    #expect(day.ticks(limit: 6, calendar: utc).allSatisfy { !$0.showsDate })

    let days = try grid(.threeDays, now: time(11, 16, 10)).ticks(limit: 4, calendar: utc)
    #expect(days.map(\.date) == [time(9, 0), time(10, 0), time(11, 0)])
    #expect(days.allSatisfy { $0.showsDate })

    let month = try grid(.thirtyDays, now: time(31, 16)).ticks(limit: 5, calendar: utc)
    #expect(month.count <= 5 && month.last?.date == time(31, 0))
    #expect(month.allSatisfy { $0.showsDate })
}

@Test func trafficTotalsFollowTheSelectionAndSayWhenTheyArePartial() throws {
    let events = LightweightEvents()
    let now = events.now
    var calendar = utc
    calendar.timeZone = .gmt
    let grid = try grid(.tenMinutes, now: now, calendar: calendar)
    func row(_ age: TimeInterval, sent: UInt64?, received: UInt64?, action: FilterAction = .allow) -> MonitorEventRow {
        let event = events.event(sequence: UInt64(age) + 1, at: now.addingTimeInterval(-age))
        let decided = RuntimeEvent(
            providerEpoch: event.providerEpoch, sequence: event.sequence, occurredAt: event.occurredAt,
            flow: event.flow, action: action, reason: .concreteDecision, policy: nil
        )
        return MonitorEventRow(event: decided, coverage: .complete, bytesInbound: received, bytesOutbound: sent)
    }
    let traffic = TrafficTimeline(rows: [
        row(500, sent: 10, received: 100),
        row(200, sent: 20, received: nil),
        row(100, sent: nil, received: nil, action: .deny),
        row(5_000, sent: 1_000, received: 1_000),
    ], grid: grid)
    #expect(traffic.bins.count == grid.count)
    #expect(traffic.total().sent == 30 && traffic.total().received == 100 && traffic.total().isPartial)
    let first = try #require(grid.slot(containing: now.addingTimeInterval(-500)))
    #expect(traffic.total(in: 0...first).sent == 10 && !traffic.total(in: 0...first).isPartial)
    // A blocked connection moves no data, so nothing is missing.
    let blocked = try #require(grid.slot(containing: now.addingTimeInterval(-100)))
    #expect(!traffic.total(in: blocked...blocked).isPartial)
    #expect(TrafficTimeline(rows: [], grid: nil) == .empty)
}

@Test func smallBarsStayVisibleAndTallOnesFit() {
    let scale = TimelineBarLayout.scale(highest: 1_000, room: 24, lowest: 10, roomBelow: 12)
    #expect(scale == 24.0 / 1_000)
    #expect(TimelineBarLayout.heights([1], scale: scale, room: 24) == [2])
    #expect(TimelineBarLayout.heights([0], scale: scale, room: 24) == [0])
    #expect(TimelineBarLayout.heights([1_000], scale: scale, room: 24) == [24])
    #expect(TimelineBarLayout.heights([999, 1], scale: scale, room: 24) == [22, 2])
    #expect(TimelineBarLayout.scale(highest: 10, room: 24, lowest: 1_000, roomBelow: 12) == 12.0 / 1_000)
    #expect(TimelineBarLayout.scale(highest: 0, room: 24, lowest: 0, roomBelow: 12) == 0)
}

@Test func aPastRangeIsNamedByItsDate() throws {
    let now = time(13, 16, 10)
    let locale = Locale(identifier: "en_US")
    func title(_ filter: MonitorTimeFilter, back steps: Int) -> String? {
        var query = MonitorQueryState(time: filter)
        for _ in 0..<steps { query.navigateTime(.previous, now: now, calendar: utc) }
        // The formatter puts narrow and thin spaces around times and dashes.
        return query.pastRangeTitle(now: now, calendar: utc, locale: locale)?
            .replacing(/[\u{2009}\u{202F}]/, with: " ")
    }
    #expect(title(.day, back: 0) == nil)
    #expect(title(.day, back: 1) == "Aug 12")
    #expect(title(.day, back: 2) == "Aug 11")
    #expect(title(.hour, back: 1) == "3:00 – 4:00 PM")
    #expect(title(.tenMinutes, back: 1) == "3:50 – 4:00 PM")
    #expect(title(.hour, back: 20)?.contains("Aug 12") == true)
    #expect(title(.month, back: 1) == "Jul 1 – Jul 31")
    #expect(title(.month, back: 12)?.contains("2025") == true)

    // Selecting part of a live range doesn't make it a past one.
    var live = MonitorQueryState(time: .tenMinutes)
    live.selectTimeRange(now.addingTimeInterval(-120)...now, now: now, calendar: utc)
    #expect(live.pausedAt != nil && !live.isPastRange)
    #expect(live.pastRangeTitle(now: now, calendar: utc, locale: locale) == nil)
}

@Test func onlyALiveRangeIsCalledToday() {
    #expect(MonitorTimeFilter.day.title(isPast: false) == MonitorTimeFilter.day.title)
    let live = Set(MonitorTimeFilter.allCases.map(\.title))
    for filter in [MonitorTimeFilter.hour, .day, .week, .month] {
        #expect(!live.contains(filter.title(isPast: true)))
    }
    #expect(MonitorTimeFilter.threeDays.title(isPast: true) == MonitorTimeFilter.threeDays.title)
}

@Test func rowsLoadedWhilePausedArentUsedForALiveRange() {
    let now = Date(timeIntervalSince1970: 1_786_444_800)
    let live = MonitorQueryState(time: .hour)
    var paused = live
    paused.selectTimeRange(now.addingTimeInterval(-120)...now.addingTimeInterval(-60), now: now)
    #expect(paused.pausedAt != nil)
    // Live rows include everything up to the pause.
    #expect(live.canReuseRows(loadedFor: live))
    #expect(paused.canReuseRows(loadedFor: live))
    #expect(paused.canReuseRows(loadedFor: paused))
    // Paused rows stop there.
    #expect(!live.canReuseRows(loadedFor: paused))
    var cleared = paused
    cleared.selectTimeRange(nil, now: now)
    #expect(!cleared.canReuseRows(loadedFor: paused))
    var otherPause = live
    let later = now.addingTimeInterval(300)
    otherPause.selectTimeRange(later.addingTimeInterval(-120)...later.addingTimeInterval(-60), now: later)
    #expect(!otherPause.canReuseRows(loadedFor: paused))
    // Another filter still needs other rows.
    #expect(!MonitorQueryState(time: .day).canReuseRows(loadedFor: live))
    // The search and the grouping don't change what's loaded.
    var searching = live
    searching.search = "app:Slack"
    searching.lens = .country
    #expect(searching.canReuseRows(loadedFor: live))
}
