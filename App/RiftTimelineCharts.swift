import Accessibility
import RiftControl
import SwiftUI

/// The values of one slot. Two parts go above the line and one below it.
struct TimelineBar: Hashable {
    var above = 0.0
    /// Drawn as an outline on top of `above`, so the two read apart without color.
    var outlined = 0.0
    var below = 0.0

    var isEmpty: Bool { above == 0 && outlined == 0 && below == 0 }
}

/// Everything the timeline draws at one moment.
struct TimelineChartData: Hashable {
    let grid: TimelineGrid
    let bars: [TimelineBar]
    /// Red for blocked connections, or the text color for bytes sent.
    let belowIsBlocked: Bool

    /// Received above the line and sent below it.
    init(traffic: TrafficTimeline, grid: TimelineGrid) {
        self.grid = grid
        bars = traffic.bins.map { TimelineBar(above: Double($0.received), below: Double($0.sent)) }
        belowIsBlocked = false
    }

    /// Allowed above the line, with no rule on top of it, and blocked below.
    init(decisions: DecisionBucketSnapshot, grid: TimelineGrid) {
        self.grid = grid
        var bars = Array(repeating: TimelineBar(), count: grid.count)
        for bucket in decisions.buckets {
            guard let slot = grid.slot(containing: bucket.start) else { continue }
            bars[slot].above += Double(bucket.allowed)
            bars[slot].outlined += Double(bucket.unresolved)
            bars[slot].below += Double(bucket.denied)
        }
        self.bars = bars
        belowIsBlocked = true
    }
}

/// The bars, the line between them, and a band behind the selected slots or the
/// one under the pointer.
struct TimelineBars: View {
    let data: TimelineChartData
    let selection: ClosedRange<Int>?
    var hovered: Int?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            let slot = size.width / CGFloat(data.grid.count)
            let width = min(6, max(2, (slot * 0.6).rounded(.down)))
            // The line stays put as numbers change. Most activity is above it.
            let line = (size.height * 0.64).rounded()
            let room = (above: Double(line) - 1, below: Double(size.height - line) - 1)
            let scale = TimelineBarLayout.scale(
                highest: data.bars.map { $0.above + $0.outlined }.max() ?? 0, room: room.above,
                lowest: data.bars.map(\.below).max() ?? 0, roomBelow: room.below
            )
            if let slots = selection ?? hovered.map({ $0...$0 }) {
                let band = CGRect(
                    x: CGFloat(slots.lowerBound) * slot, y: 0,
                    width: CGFloat(slots.count) * slot, height: size.height
                )
                let color = selection == nil ? Color.primary.opacity(contrast == .increased ? 0.25 : 0.12)
                    : .accentColor.opacity(contrast == .increased ? 0.35 : 0.2)
                context.fill(Path(band), with: .color(color))
            }
            for (index, bar) in data.bars.enumerated() where !bar.isEmpty {
                let x = (CGFloat(index) * slot + (slot - width) / 2).rounded()
                let heights = TimelineBarLayout.heights([bar.above, bar.outlined], scale: scale, room: room.above)
                let solid = CGRect(x: x, y: line - heights[0], width: width, height: heights[0])
                context.fill(Path(solid), with: .color(.primary.opacity(0.6)))
                if heights[1] > 0 {
                    let outline = CGRect(x: x, y: solid.minY - heights[1], width: width, height: heights[1])
                    context.stroke(Path(outline.insetBy(dx: 0.5, dy: 0.5)), with: .color(.primary.opacity(0.7)))
                }
                let below = TimelineBarLayout.heights([bar.below], scale: scale, room: room.below)[0]
                context.fill(
                    Path(CGRect(x: x, y: line, width: width, height: below)),
                    with: .color(data.belowIsBlocked ? Color(nsColor: .systemRed) : .primary.opacity(0.35))
                )
            }
            context.fill(
                Path(CGRect(x: 0, y: line, width: size.width, height: 1)),
                with: .color(Color(nsColor: .separatorColor))
            )
        }
    }
}

/// Times under the bars. A label that would touch "Now" is left out.
struct TimelineAxis: View {
    let grid: TimelineGrid
    let isLive: Bool
    @Environment(\.calendar) private var calendar
    private static let labelWidth: CGFloat = 76

    var body: some View {
        Canvas { context, size in
            func draw(_ text: Text, at x: CGFloat, anchor: UnitPoint, avoiding taken: ClosedRange<CGFloat>?) -> ClosedRange<CGFloat>? {
                let label = context.resolve(text.font(.caption).monospacedDigit().foregroundStyle(.secondary))
                let width = label.measure(in: size).width
                let left = min(max(x - width * anchor.x, 0), size.width - width)
                let span = (left - 10)...(left + width + 10)
                guard taken?.overlaps(span) != true else { return nil }
                context.draw(label, at: CGPoint(x: left, y: size.height / 2), anchor: .leading)
                return span
            }
            let end = isLive ? draw(Text("Now"), at: size.width, anchor: .trailing, avoiding: nil) : nil
            for tick in grid.ticks(limit: Int(size.width / Self.labelWidth), calendar: calendar) {
                let x = CGFloat(tick.slot) / CGFloat(grid.count) * size.width
                _ = draw(Text(tick.title), at: x, anchor: .center, avoiding: end)
            }
        }
        .accessibilityHidden(true)
    }
}

extension TimelineGrid.Tick {
    var title: String {
        showsDate
            ? date.formatted(.dateTime.month(.abbreviated).day())
            : date.formatted(date: .omitted, time: .shortened)
    }
}

extension TimelineGrid {
    /// When some slots start and end, as precisely as the slots are wide.
    func title(of slots: ClosedRange<Int>) -> String {
        guard let time = interval(of: slots) else { return "" }
        let width = edges[1].timeIntervalSince(edges[0])
        if width >= 86_400 {
            // The last day ends at the next midnight, which has the wrong date.
            let days = [time.lowerBound, max(time.lowerBound, time.upperBound.addingTimeInterval(-1))]
                .map { $0.formatted(.dateTime.month(.abbreviated).day()) }
            return days[0] == days[1] ? days[0] : "\(days[0]) – \(days[1])"
        }
        let isWholeMinutes = [time.lowerBound, time.upperBound].allSatisfy {
            Calendar.autoupdatingCurrent.component(.second, from: $0) == 0
        }
        if !isWholeMinutes { return time.formatted(.interval.hour().minute().second()) }
        let isOneDay = end.timeIntervalSince(start) <= 90_000
        return time.formatted(isOneDay
            ? .interval.hour().minute()
            : .interval.month(.abbreviated).day().hour().minute())
    }
}

/// The chart as VoiceOver's audio graph.
struct TimelineChartDescriptor: AXChartDescriptorRepresentable {
    let title: String
    let data: TimelineChartData
    let aboveTitle: String
    let belowTitle: String

    func makeChartDescriptor() -> AXChartDescriptor {
        let slots = data.bars.indices.map { data.grid.title(of: $0...$0) }
        let highest = data.bars.reduce(1) { max($0, $1.above + $1.outlined, $1.below) }
        func series(_ name: String, _ value: (TimelineBar) -> Double) -> AXDataSeriesDescriptor {
            AXDataSeriesDescriptor(name: name, isContinuous: false, dataPoints: zip(slots, data.bars).map {
                AXDataPoint(x: $0, y: value($1))
            })
        }
        return AXChartDescriptor(
            title: title, summary: nil,
            xAxis: AXCategoricalDataAxisDescriptor(title: String(localized: "Time"), categoryOrder: slots),
            yAxis: AXNumericDataAxisDescriptor(
                title: title, range: 0...highest, gridlinePositions: []
            ) { $0.formatted(.number.notation(.compactName)) },
            series: [series(aboveTitle) { $0.above + $0.outlined }, series(belowTitle) { $0.below }]
        )
    }
}

/// Received bytes above a hairline and sent bytes below it, for the menu bar
/// panel.
struct TrafficBars: View {
    let snapshot: LiveTrafficSnapshot

    var body: some View {
        if let grid = snapshot.grid {
            TimelineBars(data: TimelineChartData(traffic: snapshot, grid: grid), selection: nil)
                .accessibilityHidden(true)
        }
    }
}
