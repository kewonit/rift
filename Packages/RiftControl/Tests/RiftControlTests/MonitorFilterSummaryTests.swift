import Foundation
import RiftCore
import Testing
@testable import RiftControl

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

private func text(_ query: MonitorQueryState, timelineShown: Bool = false) -> String? {
    MonitorFilterSummary.text(
        for: query, now: listNow, timelineShown: timelineShown, countryName: { ["JP": "Japan"][$0] },
        calendar: calendar, locale: Locale(identifier: "en_US")
    )?.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{2009}", with: " ")
}

@Test func nothingShowsWithoutFilters() {
    #expect(text(MonitorQueryState(time: .tenMinutes)) == nil)
    // The search field already shows its own text.
    #expect(text(MonitorQueryState(search: "slack", time: .day)) == nil)
}

@Test func filtersReadAsOneLine() {
    var query = MonitorQueryState(decision: .denied, time: .tenMinutes)
    #expect(text(query) == "Blocked, last 10 minutes")
    query.country = "JP"
    #expect(text(query) == "Japan, blocked, last 10 minutes")
    query.direction = .incoming
    query.locality = .local
    query.owner = .system
    #expect(text(query) == "Japan, blocked, incoming, local network, system services, last 10 minutes")
}

@Test func newTodayDoesntRepeatTheDay() {
    var query = MonitorQueryState(time: .tenMinutes)
    query.showOnlyNewToday(true)
    #expect(text(query) == "New today")
}

@Test func aPastOrChosenTimeSaysWhen() {
    var query = MonitorQueryState(time: .tenMinutes)
    query.navigateTime(.previous, now: listNow, calendar: calendar)
    #expect(text(query)?.contains("–") == true)
    query.showNow()
    #expect(text(query) == nil)
    query.startFromNow(listNow.addingTimeInterval(-120))
    #expect(text(query) == "Since \(clock(listNow.addingTimeInterval(-120)))")
}

@Test func theTimelineAlreadySaysTheTime() {
    var query = MonitorQueryState(time: .day)
    query.navigateTime(.previous, now: listNow, calendar: calendar)
    #expect(text(query) == query.pastRangeTitle(now: listNow, calendar: calendar, locale: Locale(identifier: "en_US")))
    #expect(text(query, timelineShown: true) == nil)
    query.decision = .denied
    #expect(text(query, timelineShown: true) == "Blocked")
    // Clear leaves the time it doesn't name.
    query.clearFilters(keepsTime: true)
    #expect(query.isPastRange && query.decision == .all)
    // Only this line says when From Now started.
    query.startFromNow(listNow)
    #expect(text(query, timelineShown: true) == "Since \(clock(listNow))")
}

private func clock(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(
        date: .omitted, time: .shortened, locale: Locale(identifier: "en_US"),
        calendar: calendar, timeZone: calendar.timeZone
    )).replacingOccurrences(of: "\u{202F}", with: " ")
}

@Test func clearingFiltersKeepsTheSearchAndTimeRange() {
    var query = MonitorQueryState(
        search: "slack", lens: .domain, decision: .denied, direction: .incoming, locality: .local,
        owner: .system, time: .hour, timeAnchor: listNow
    )
    query.country = "JP"
    query.newToday = true
    query.clearFilters()
    #expect(query == MonitorQueryState(search: "slack", lens: .domain, time: .hour))
}
