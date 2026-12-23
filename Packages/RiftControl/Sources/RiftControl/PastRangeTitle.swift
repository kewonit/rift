import Foundation

extension MonitorTimeFilter {
    /// The name in the time range menu. A past range isn't this hour or today.
    public func title(isPast: Bool) -> String {
        guard isPast else { return title }
        return switch self {
        case .hour: String(localized: "1 hour", bundle: .module)
        case .day: String(localized: "1 day", bundle: .module)
        case .week: String(localized: "1 week", bundle: .module)
        case .month: String(localized: "1 month", bundle: .module)
        case .all, .twoMinutes, .tenMinutes, .fiveHours, .threeDays, .thirtyDays: title
        }
    }
}

extension MonitorQueryState {
    /// True after going back in time, but not while part of a live range is
    /// selected.
    public var isPastRange: Bool { timeAnchor != nil }

    /// When a past range was, such as "Aug 11", or nil while the range is live.
    /// Days have only a date, and shorter ranges of today only a time.
    public func pastRangeTitle(
        now: Date,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        guard isPastRange, let window = baseTimeWindow(now: now, calendar: calendar),
              let start = window.start, let end = window.end else { return nil }
        // A day ends at the next midnight, which has the wrong date.
        let last = max(start, end.addingTimeInterval(-1))
        var date = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).day()
        if !calendar.isDate(start, equalTo: now, toGranularity: .year) { date = date.year() }
        switch time {
        case .day, .threeDays, .week, .month, .thirtyDays, .all:
            let days = [start.formatted(date), last.formatted(date)]
            return days[0] == days[1] ? days[0] : days.joined(separator: " \u{2013} ")
        case .twoMinutes, .tenMinutes, .hour, .fiveHours:
            var times = Date.IntervalFormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .hour().minute()
            let isToday = calendar.isDate(start, inSameDayAs: now) && calendar.isDate(last, inSameDayAs: now)
            if !isToday { times = times.month(.abbreviated).day() }
            return (start..<end).formatted(times)
        }
    }
}
