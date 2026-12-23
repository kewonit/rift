import Foundation

/// The slots of time along the timeline. Slots start at round times, so bars
/// keep their place while a live range moves with the clock. The first and last
/// slot can reach past the range.
public struct TimelineGrid: Sendable, Hashable {
    /// Where each slot starts, then where the last one ends.
    public let edges: [Date]
    public let start: Date
    public let end: Date

    public init?(edges: [Date], start: Date, end: Date) {
        guard edges.count > 1, start < end,
              zip(edges, edges.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        self.edges = edges
        self.start = start
        self.end = end
    }

    public var count: Int { edges.count - 1 }

    /// The slot holding `date`, or nil when it's outside the grid.
    public func slot(containing date: Date) -> Int? {
        guard let first = edges.first, let last = edges.last, date >= first, date < last else { return nil }
        var low = 0
        var high = count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if edges[middle] <= date { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// The slot at a point along the chart, from 0 to 1. Points past either end
    /// give the slot at that end, so a drag can leave the chart.
    public func slot(at fraction: Double) -> Int {
        guard fraction.isFinite else { return 0 }
        return min(max(Int((fraction * Double(count)).rounded(.down)), 0), count - 1)
    }

    /// The time some slots cover, kept inside the range.
    public func interval(of slots: ClosedRange<Int>) -> Range<Date>? {
        guard slots.lowerBound >= 0, slots.upperBound < count else { return nil }
        let lower = max(edges[slots.lowerBound], start)
        let upper = min(edges[slots.upperBound + 1], end)
        return lower < upper ? lower..<upper : nil
    }
}

extension TimelineGrid {
    /// A slot whose start is worth a label under the chart.
    public struct Tick: Sendable, Hashable {
        public let slot: Int
        public let date: Date
        /// True when the date says more than the time.
        public let showsDate: Bool
    }

    private static let timeSteps = [60, 120, 300, 600, 900, 1_800, 3_600, 7_200, 10_800, 21_600, 43_200]

    /// At most `limit` labels, at the roundest times that fit.
    public func ticks(limit: Int, calendar: Calendar = .autoupdatingCurrent) -> [Tick] {
        guard limit > 0 else { return [] }
        let starts = edges.dropLast().enumerated().map { slot, date in
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            let seconds = (time.hour ?? 0) * 3_600 + (time.minute ?? 0) * 60 + (time.second ?? 0)
            return (slot: slot, date: date, seconds: seconds)
        }
        let isOneDay = end.timeIntervalSince(start) <= 90_000
        for step in Self.timeSteps {
            let round = starts.filter { $0.seconds % step == 0 }
            guard round.count <= limit else { continue }
            // Only midnights left: count days instead.
            guard round.contains(where: { $0.seconds != 0 }) else { break }
            return round.map { Tick(slot: $0.slot, date: $0.date, showsDate: $0.seconds == 0 && !isOneDay) }
        }
        let days = starts.filter { $0.seconds == 0 }
        let stride = max(1, Int((Double(days.count) / Double(limit)).rounded(.up)))
        return days.enumerated()
            .filter { (days.count - 1 - $0.offset) % stride == 0 }
            .map { Tick(slot: $0.element.slot, date: $0.element.date, showsDate: true) }
    }
}

extension MonitorTimeFilter {
    private enum Slot {
        case seconds(Int)
        case hours(Int)
        case days(Int)
    }

    private func slot(from start: Date, to end: Date) -> Slot {
        switch self {
        case .twoMinutes: .seconds(5)
        case .tenMinutes: .seconds(30)
        case .hour: .seconds(120)
        case .fiveHours: .seconds(600)
        case .day: .hours(1)
        case .threeDays: .hours(3)
        case .week: .hours(6)
        case .month, .thirtyDays: .days(1)
        case .all:
            switch end.timeIntervalSince(start) / 86_400 {
            case ...62: .days(1)
            case ...434: .days(7)
            default: .days(28)
            }
        }
    }

    /// The timeline's slots over `window`. All history starts at `earliest`,
    /// the oldest connection.
    func timelineGrid(
        window: MonitorTimeWindow,
        earliest: Date?,
        now: Date,
        calendar: Calendar
    ) -> TimelineGrid? {
        let end = window.end ?? MonitorTimeWindow.exclusiveEnd(after: now)
        let start = window.start ?? min(earliest ?? end, end.addingTimeInterval(-86_400))
        guard start < end else { return nil }
        let day = calendar.startOfDay(for: start)
        var edges: [Date] = []
        switch slot(from: start, to: end) {
        case .seconds(let width):
            // Counting from midnight keeps edges round in every time zone.
            let width = Double(width)
            let first = floor(start.timeIntervalSince(day) / width)
            var index = first
            repeat {
                edges.append(day.addingTimeInterval(index * width))
                index += 1
            } while edges[edges.count - 1] < end
        case .hours(let hours):
            var date = day
            days: while true {
                guard let next = calendar.date(byAdding: .day, value: 1, to: date), next > date else { return nil }
                var edge = date
                // A day with a clock change is an hour longer or shorter. Its
                // last slot takes up the difference.
                while next.timeIntervalSince(edge) >= Double(hours) * 1_800 {
                    edges.append(edge)
                    if edge >= end { break days }
                    edge = edge.addingTimeInterval(Double(hours) * 3_600)
                }
                date = next
            }
            while edges.count > 2, edges[1] <= start { edges.removeFirst() }
        case .days(let count):
            var date = day
            edges.append(date)
            while date < end {
                guard let next = calendar.date(byAdding: .day, value: count, to: date), next > date else { return nil }
                edges.append(next)
                date = next
            }
        }
        return TimelineGrid(edges: edges, start: start, end: end)
    }
}

extension MonitorQueryState {
    /// The timeline's slots for the range on screen.
    public func timelineGrid(
        now: Date,
        earliest: Date? = nil,
        calendar: Calendar = .autoupdatingCurrent
    ) -> TimelineGrid? {
        baseTimeWindow(now: now, calendar: calendar).flatMap {
            time.timelineGrid(window: $0, earliest: earliest, now: pausedAt ?? now, calendar: calendar)
        }
    }

    /// Shows only the chosen slots, or the whole range with nil.
    public mutating func select(
        _ selection: TimelineSelection?,
        in grid: TimelineGrid,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        let interval = selection.flatMap { grid.interval(of: $0.slots) }
        selectTimeRange(interval.map {
            $0.lowerBound...Date(timeIntervalSinceReferenceDate: $0.upperBound.timeIntervalSinceReferenceDate.nextDown)
        }, now: now, calendar: calendar)
    }
}
