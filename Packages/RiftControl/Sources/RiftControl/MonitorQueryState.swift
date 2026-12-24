import RiftCore
import Foundation

public struct MonitorQueryState: Sendable, Hashable {
    public var search: String
    public var lens: MonitorLens
    public var decision: MonitorDecisionFilter
    public var direction: MonitorDirectionFilter
    public var locality: MonitorLocalityFilter
    public var owner: MonitorOwnerFilter
    public var time: MonitorTimeFilter
    public var timeAnchor: Date?
    public var selectedTimeRange: ClosedRange<Date>?
    /// When a live range stopped following the clock, because part of it was
    /// selected.
    public private(set) var pausedAt: Date?
    public var sort: MonitorSort
    /// Narrows to one country, from a click on the map.
    public var country: String?
    /// Hides connections from before this moment, to watch only what happens
    /// next. Set with From Now.
    public var startsAt: Date?
    /// Shows only servers an app first connected to today.
    public var newToday = false

    public init(
        search: String = "",
        lens: MonitorLens = .application,
        decision: MonitorDecisionFilter = .all,
        direction: MonitorDirectionFilter = .all,
        locality: MonitorLocalityFilter = .all,
        owner: MonitorOwnerFilter = .all,
        time: MonitorTimeFilter = .day,
        timeAnchor: Date? = nil,
        selectedTimeRange: ClosedRange<Date>? = nil,
        sort: MonitorSort = .recent
    ) {
        self.search = search
        self.lens = lens
        self.decision = decision
        self.direction = direction
        self.locality = locality
        self.owner = owner
        self.time = time
        self.timeAnchor = time == .all ? nil : timeAnchor
        self.selectedTimeRange = selectedTimeRange
        self.sort = sort
    }

    public var isLiveTimeRange: Bool { timeAnchor == nil && pausedAt == nil }
    /// True whenever what's on screen isn't happening now.
    public var isViewingPast: Bool { timeAnchor != nil || selectedTimeRange != nil }
    public var canNavigateBackward: Bool { time.supportsNavigation }
    public var canNavigateForward: Bool { time.supportsNavigation && timeAnchor != nil }

    public func baseTimeWindow(
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> MonitorTimeWindow? {
        guard let pausedAt else { return time.window(now: now, anchor: timeAnchor, calendar: calendar) }
        // All history has no end of its own.
        return time == .all
            ? MonitorTimeWindow(start: nil, end: MonitorTimeWindow.exclusiveEnd(after: pausedAt))
            : time.window(now: pausedAt, calendar: calendar)
    }

    /// Whether rows loaded for `loaded` include every row this time range
    /// needs. Rows loaded while a range was paused stop at that moment, so a
    /// live range can't use them.
    public func canReuseRows(loadedFor loaded: MonitorQueryState) -> Bool {
        time == loaded.time && timeAnchor == loaded.timeAnchor
            && (loaded.pausedAt == nil || loaded.pausedAt == pausedAt)
    }

    public func effectiveTimeWindow(
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> MonitorTimeWindow? {
        guard var base = baseTimeWindow(now: now, calendar: calendar) else { return nil }
        if let startsAt, !isViewingPast {
            let start = max(base.start ?? startsAt, startsAt)
            guard let narrowed = MonitorTimeWindow(start: start, end: base.end) else { return nil }
            base = narrowed
        }
        guard let selectedTimeRange else { return base }
        return base.intersecting(selectedTimeRange)
    }

    /// Starts the list over: back to live, showing only what happens from now.
    public mutating func startFromNow(_ now: Date) {
        showNow()
        startsAt = now
    }

    public mutating func selectTimeFilter(_ value: MonitorTimeFilter) {
        time = value
        if value == .all { timeAnchor = nil }
        clearTimeRange()
    }

    public mutating func selectTimeRange(
        _ range: ClosedRange<Date>?,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        guard let range else {
            clearTimeRange()
            return
        }
        guard let base = baseTimeWindow(now: now, calendar: calendar),
              let normalized = base.intersecting(range),
              let start = normalized.start, let end = normalized.end else {
            clearTimeRange()
            return
        }
        // Without this, a live range would move out from under the selection.
        if isLiveTimeRange { pausedAt = now }
        selectedTimeRange = start...Date(
            timeIntervalSinceReferenceDate: end.timeIntervalSinceReferenceDate.nextDown
        )
        startsAt = nil
    }

    private mutating func clearTimeRange() {
        selectedTimeRange = nil
        pausedAt = nil
    }

    public mutating func navigateTime(
        _ direction: MonitorTimeNavigation,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        guard time.supportsNavigation else { return }
        if direction == .next, timeAnchor == nil { return }
        guard let shown = baseTimeWindow(now: now, calendar: calendar)?.start,
              let targetDate = time.date(
                byAdding: direction == .previous ? -1 : 1, to: shown, calendar: calendar
              ),
              let target = time.interval(containing: targetDate, calendar: calendar),
              let live = time.window(now: now, calendar: calendar)?.start else { return }
        // A range that would overlap the live one is the live one.
        timeAnchor = direction == .next && target.end > live ? nil : target.start
        clearTimeRange()
        if timeAnchor != nil { startsAt = nil }
    }

    public mutating func showNow() {
        timeAnchor = nil
        clearTimeRange()
    }

    public func apply(
        to rows: [MonitorEventRow],
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        context: MonitorSearchContext = .none
    ) -> [MonitorDisplayRow] {
        apply(
            to: rows,
            now: now,
            calendar: calendar,
            context: context,
            cancellationCheck: {}
        )
    }

    public func applyCancellable(
        to rows: [MonitorEventRow],
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) throws -> [MonitorDisplayRow] {
        try apply(
            to: rows,
            now: now,
            calendar: calendar,
            cancellationCheck: { try Task.checkCancellation() }
        )
    }

    func apply(
        to rows: [MonitorEventRow],
        now: Date,
        calendar: Calendar = .autoupdatingCurrent,
        context: MonitorSearchContext = .none,
        cancellationCheck: () throws -> Void
    ) rethrows -> [MonitorDisplayRow] {
        guard let window = effectiveTimeWindow(now: now, calendar: calendar) else { return [] }
        return try MonitorQuery.filter(
            rows,
            search: search,
            lens: lens,
            decision: decision,
            direction: direction,
            locality: locality,
            owner: owner,
            timeWindow: window,
            sort: sort,
            country: country,
            newSince: newToday ? calendar.startOfDay(for: now) : nil,
            context: context,
            cancellationCheck: cancellationCheck
        )
    }

    public mutating func clearExcludingFilters() {
        search = ""
        clearFilters()
        time = .all
    }

    /// Back to live with every connection in the time range. The search stays,
    /// because its field shows it and has its own way to clear it.
    /// - Parameter keepsTime: the timeline shows the selected or past time and
    ///   has its own way to clear it.
    public mutating func clearFilters(keepsTime: Bool = false) {
        country = nil
        decision = .all
        direction = .all
        locality = .all
        owner = .all
        newToday = false
        if !keepsTime { showNow() }
        startsAt = nil
    }

    /// Turns New Today on or off. Turning it on widens a shorter time range,
    /// which would hide most of the day.
    public mutating func showOnlyNewToday(_ value: Bool) {
        newToday = value
        if value { selectTimeFilter(.day); timeAnchor = nil; startsAt = nil }
    }
}
