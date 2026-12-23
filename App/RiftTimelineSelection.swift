import AppKit
import RiftControl
import SwiftUI

/// The timeline's chart. Drag across it, click a bar, or use the arrow keys to
/// show only part of the range.
struct TimelineChart: View {
    static let barsHeight: CGFloat = 38
    static let axisHeight: CGFloat = 16

    let mode: RiftTimelineMode
    let data: TimelineChartData
    let now: Date
    let isSelectable: Bool
    /// What happened in some slots, in words, or nil when nothing did.
    let summary: (ClosedRange<Int>) -> String?
    @Binding var query: MonitorQueryState

    /// A drag keeps the chart it started on, so bars don't move under it.
    private struct Drag {
        let data: TimelineChartData
        let now: Date
        var selection: TimelineSelection
    }

    @Environment(\.calendar) private var calendar
    @State private var drag: Drag?
    @State private var dragWasCancelled = false
    /// Which end of the selection the arrow keys move.
    @State private var latest: TimelineSelection?
    @State private var hovered: Int?
    @State private var labelSpan: ClosedRange<CGFloat>?
    @State private var focusCameFromPointer = false
    @FocusState private var isFocused: Bool

    private var shown: TimelineChartData { drag?.data ?? data }

    private var selection: TimelineSelection? {
        if let drag { return drag.selection }
        guard let range = query.selectedTimeRange,
              let chosen = TimelineSelection(range, in: data.grid) else { return nil }
        return latest?.slots == chosen.slots ? latest : chosen
    }

    /// The slots the label under the chart describes.
    private var labeled: ClosedRange<Int>? {
        if let selection { return selection.slots }
        guard let hovered, shown.bars.indices.contains(hovered), !shown.bars[hovered].isEmpty else { return nil }
        return hovered...hovered
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                TimelineBars(data: shown, selection: selection?.slots)
                    .frame(height: Self.barsHeight)
                TimelineAxis(
                    grid: shown.grid, isLive: query.isLiveTimeRange,
                    covered: labeled == nil ? nil : labelSpan
                )
                .frame(height: Self.axisHeight)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(width: proxy.size.width), isEnabled: isSelectable)
            .onContinuousHover { phase in
                if case .active(let point) = phase { hovered = slot(at: point.x, width: proxy.size.width) } else { hovered = nil }
            }
            .modifier(TimelineChartAccessibility(
                mode: mode, data: shown, value: accessibilityValue, isSelectable: isSelectable,
                hasSelection: selection != nil, step: step, clear: clear
            ))
            .overlay(alignment: .bottomLeading) { label(width: proxy.size.width) }
        }
        .frame(height: Self.barsHeight + Self.axisHeight)
        .focusable(isSelectable, interactions: .edit)
        .focused($isFocused)
        .focusEffectDisabled(focusCameFromPointer)
        .onChange(of: isFocused) { _, focused in if !focused { focusCameFromPointer = false } }
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            focusCameFromPointer = false
            step(press.key == .leftArrow ? -1 : 1, extending: press.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(.escape) {
            guard selection != nil else { return .ignored }
            clear()
            return .handled
        }
        .onChange(of: mode) { _, _ in hovered = nil }
    }

    /// The times under the selection, or the bar under the pointer.
    @ViewBuilder
    private func label(width: CGFloat) -> some View {
        if let labeled {
            let slot = width / CGFloat(shown.grid.count)
            CenteredWithinBounds(center: CGFloat(labeled.lowerBound + labeled.upperBound + 1) / 2 * slot) {
                HStack(spacing: RiftDesign.Spacing.s) {
                    Text(shown.grid.title(of: labeled)).monospacedDigit()
                    if drag == nil, query.selectedTimeRange != nil {
                        Button("Clear", action: clear)
                            .buttonStyle(.link)
                            .help("Show the whole range again (Esc)")
                    } else if drag == nil, let summary = summary(labeled) {
                        Text(summary).foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .lineLimit(1)
                .fixedSize()
                .onGeometryChange(for: ClosedRange<CGFloat>.self) {
                    let frame = $0.frame(in: .named(Self.space))
                    return frame.minX...max(frame.minX, frame.maxX)
                } action: { labelSpan = $0 }
            }
            .frame(width: width, height: Self.axisHeight)
            .coordinateSpace(.named(Self.space))
            .allowsHitTesting(drag == nil && query.selectedTimeRange != nil)
        }
    }

    private nonisolated static let space = "timeline label"

    // MARK: Selecting

    private func slot(at x: CGFloat, width: CGFloat) -> Int {
        shown.grid.slot(at: Double(x / max(width, 1)))
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !dragWasCancelled else { return }
                if drag == nil {
                    focusCameFromPointer = true
                    isFocused = true
                    let start = slot(at: value.startLocation.x, width: width)
                    let extends = NSEvent.modifierFlags.contains(.shift)
                    drag = Drag(
                        data: data, now: now,
                        selection: extends ? selection ?? TimelineSelection(slot: start) : TimelineSelection(slot: start)
                    )
                }
                guard let current = drag?.selection else { return }
                drag?.selection = current.extended(to: slot(at: value.location.x, width: width))
            }
            .onEnded { _ in
                defer { drag = nil; dragWasCancelled = false }
                guard let drag else { return }
                let slots = drag.selection.slots
                // A click where nothing happened clears, like a click on empty space.
                let isEmptyClick = slots.count == 1 && drag.data.bars[slots.lowerBound].isEmpty
                choose(isEmptyClick ? nil : drag.selection, in: drag.data.grid, now: drag.now)
            }
    }

    private func choose(_ selection: TimelineSelection?, in grid: TimelineGrid, now: Date) {
        latest = selection
        var changed = query
        changed.select(selection, in: grid, now: now, calendar: calendar)
        query = changed
    }

    private func clear() {
        if drag != nil {
            drag = nil
            dragWasCancelled = true
        } else {
            choose(nil, in: data.grid, now: now)
        }
    }

    private func step(_ offset: Int, extending: Bool) {
        guard isSelectable, drag == nil else { return }
        let grid = data.grid
        guard let selection else {
            return choose(TimelineSelection(slot: grid.count - 1), in: grid, now: now)
        }
        choose(extending ? selection.extended(by: offset, in: grid) : selection.moved(by: offset, in: grid), in: grid, now: now)
    }

    private var accessibilityValue: String {
        let slots = selection?.slots ?? 0...(shown.grid.count - 1)
        let time = shown.grid.title(of: slots)
        return "\(time): \(summary(slots) ?? mode.emptyText)"
    }
}

/// The VoiceOver path: swipe up or down to move the selection, and actions to
/// extend or clear it.
private struct TimelineChartAccessibility: ViewModifier {
    let mode: RiftTimelineMode
    let data: TimelineChartData
    let value: String
    let isSelectable: Bool
    let hasSelection: Bool
    let step: (Int, Bool) -> Void
    let clear: () -> Void

    private var title: String {
        mode == .traffic ? String(localized: "Traffic over time") : String(localized: "Decisions over time")
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let element = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityChartDescriptor(TimelineChartDescriptor(
                title: title, data: data,
                aboveTitle: mode == .traffic ? String(localized: "Received") : String(localized: "Allowed"),
                belowTitle: mode == .traffic ? String(localized: "Sent") : String(localized: "Blocked")
            ))
        if isSelectable {
            element
                .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1, false) }
                .accessibilityActions {
                    if hasSelection {
                        Button("Extend Selection Earlier") { step(-1, true) }
                        Button("Extend Selection Later") { step(1, true) }
                        Button("Clear Selection", action: clear)
                    }
                }
        } else {
            element
        }
    }
}

/// Centers one view on a point, but never past the edges.
private struct CenteredWithinBounds: Layout {
    let center: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let width = view.sizeThatFits(.unspecified).width
            let x = min(max(center - width / 2, 0), max(0, bounds.width - width))
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        }
    }
}
