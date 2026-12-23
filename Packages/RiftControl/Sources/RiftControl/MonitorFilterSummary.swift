import Foundation

/// The active filters in one line, such as "Japan, blocked, last 10 minutes".
public enum MonitorFilterSummary {
    /// Nil when every connection in a live time range shows. The search isn't
    /// included, because its field already shows it.
    /// - Parameter timelineShown: the timeline already says which time shows.
    public static func text(
        for query: MonitorQueryState,
        now: Date,
        timelineShown: Bool = false,
        countryName: (String) -> String?,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        var parts: [String] = []
        if let country = query.country { parts.append(countryName(country) ?? country) }
        switch query.decision {
        case .all: break
        case .allowed: parts.append(String(localized: "allowed", bundle: .module, comment: "A filter in a list, like “Japan, allowed, today”"))
        case .denied: parts.append(String(localized: "blocked", bundle: .module, comment: "A filter in a list, like “Japan, blocked, today”"))
        case .unresolved: parts.append(String(localized: "no rule", bundle: .module, comment: "A filter in a list, like “Japan, no rule, today”"))
        }
        switch query.direction {
        case .all: break
        case .incoming: parts.append(String(localized: "incoming", bundle: .module, comment: "A filter in a list, like “Japan, incoming, today”"))
        case .outgoing: parts.append(String(localized: "outgoing", bundle: .module, comment: "A filter in a list, like “Japan, outgoing, today”"))
        }
        switch query.locality {
        case .all: break
        case .internet: parts.append(String(localized: "internet", bundle: .module, comment: "A filter in a list, like “blocked, internet, today”"))
        case .local: parts.append(String(localized: "local network", bundle: .module, comment: "A filter in a list, like “blocked, local network, today”"))
        }
        switch query.owner {
        case .all: break
        case .user: parts.append(String(localized: "your apps", bundle: .module, comment: "A filter in a list, like “blocked, your apps, today”"))
        case .system: parts.append(String(localized: "system services", bundle: .module, comment: "A filter in a list, like “blocked, system services, today”"))
        case .unknown: parts.append(String(localized: "unknown owner", bundle: .module, comment: "A filter in a list, like “blocked, unknown owner, today”"))
        }
        if query.newToday { parts.append(String(localized: "new today", bundle: .module, comment: "A filter in a list, like “Japan, new today”")) }
        let startsLater = query.startsAt != nil && !query.isViewingPast
        if startsLater || query.isViewingPast && !timelineShown {
            parts.append(period(of: query, now: now, calendar: calendar, locale: locale))
        } else if parts.isEmpty {
            return nil
        } else if !timelineShown, !(query.newToday && query.time == .day) {
            parts.append(live(query.time))
        }
        let text = parts.joined(separator: String(localized: ", ", bundle: .module, comment: "Between filters in a list"))
        return text.prefix(1).localizedUppercase + text.dropFirst()
    }

    /// A stretch of time, with the day when it isn't today.
    private static func period(
        of query: MonitorQueryState,
        now: Date,
        calendar: Calendar,
        locale: Locale
    ) -> String {
        guard let window = query.effectiveTimeWindow(now: now, calendar: calendar), let start = window.start else {
            return live(query.time)
        }
        if query.selectedTimeRange == nil,
           let title = query.pastRangeTitle(now: now, calendar: calendar, locale: locale) { return title }
        let isToday = calendar.isDate(start, inSameDayAs: now)
        if !query.isViewingPast {
            let time = start.formatted(style(date: isToday ? .omitted : .abbreviated, calendar: calendar, locale: locale))
            return String(localized: "since \(time)", bundle: .module, comment: "A filter in a list, like “blocked, since 4:10 PM”")
        }
        let end = max(start, window.end ?? now)
        var format = Date.IntervalFormatStyle(
            date: isToday ? .omitted : .abbreviated, time: .shortened, locale: locale, calendar: calendar
        )
        format.timeZone = calendar.timeZone
        return format.format(start..<end)
    }

    private static func style(
        date: Date.FormatStyle.DateStyle,
        calendar: Calendar,
        locale: Locale
    ) -> Date.FormatStyle {
        Date.FormatStyle(date: date, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    private static func live(_ time: MonitorTimeFilter) -> String {
        switch time {
        case .all: String(localized: "all history", bundle: .module, comment: "A filter in a list, like “blocked, all history”")
        case .hour: String(localized: "this hour", bundle: .module, comment: "A filter in a list, like “blocked, this hour”")
        case .day: String(localized: "today", bundle: .module, comment: "A filter in a list, like “blocked, today”")
        case .week: String(localized: "this week", bundle: .module, comment: "A filter in a list, like “blocked, this week”")
        case .month: String(localized: "this month", bundle: .module, comment: "A filter in a list, like “blocked, this month”")
        case .twoMinutes: String(localized: "last 2 minutes", bundle: .module, comment: "A filter in a list, like “blocked, last 2 minutes”")
        case .tenMinutes: String(localized: "last 10 minutes", bundle: .module, comment: "A filter in a list, like “blocked, last 10 minutes”")
        case .fiveHours: String(localized: "last 5 hours", bundle: .module, comment: "A filter in a list, like “blocked, last 5 hours”")
        case .threeDays: String(localized: "last 3 days", bundle: .module, comment: "A filter in a list, like “blocked, last 3 days”")
        case .thirtyDays: String(localized: "last 30 days", bundle: .module, comment: "A filter in a list, like “blocked, last 30 days”")
        }
    }
}
