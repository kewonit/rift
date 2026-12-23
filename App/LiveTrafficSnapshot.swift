import Foundation
import RiftControl

/// The timeline's traffic, under the name the Map page uses.
typealias LiveTrafficSnapshot = TrafficTimeline

/// Only the menu bar panel uses these.
extension TrafficTimeline {
    var sent: UInt64 { total().sent }
    var received: UInt64 { total().received }
    var partial: Bool { total().isPartial }
    var maximum: UInt64 { bins.reduce(0) { max($0, $1.sent, $1.received) } }

    static func make(rows: [MonitorEventRow], bounds: (start: Date, end: Date)) -> TrafficTimeline {
        let slots = 30
        let width = bounds.end.timeIntervalSince(bounds.start) / Double(slots)
        let edges = (0...slots).map { bounds.start.addingTimeInterval(Double($0) * width) }
        return TrafficTimeline(rows: rows, grid: TimelineGrid(edges: edges, start: bounds.start, end: bounds.end))
    }
}
