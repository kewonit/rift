import RiftControl
import SwiftUI

enum RiftTimelineMode: String, CaseIterable, Identifiable {
    case traffic = "Traffic"
    case decisions = "Decisions"
    var id: String { rawValue }

    var emptyText: String {
        self == .traffic ? String(localized: "No traffic") : String(localized: "No connections")
    }
}

/// The row between the map and the table: traffic or decisions over the time
/// range that the table shows.
struct RiftTimeline: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.openSettings) private var openSettings
    @Binding var mode: RiftTimelineMode
    @Binding var query: MonitorQueryState
    let traffic: LiveTrafficSnapshot
    let decisions: DecisionBucketSnapshot
    let now: Date
    let isMinimal: Bool

    static let ranges: [MonitorTimeFilter] = [
        .twoMinutes, .tenMinutes, .hour, .fiveHours, .day,
        .threeDays, .week, .month, .thirtyDays, .all,
    ]
    private static let totalsWidth: CGFloat = 200
    private static let lineHeight: CGFloat = 16

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: RiftDesign.Spacing.l) {
                totals.frame(width: Self.totalsWidth, alignment: .leading)
                chart
                range
            }
            // Too narrow for one row, as with the inspector open in a small window.
            VStack(spacing: RiftDesign.Spacing.s) {
                HStack(alignment: .top, spacing: RiftDesign.Spacing.s) {
                    totals.frame(maxWidth: .infinity, alignment: .leading)
                    range
                }
                chart
            }
        }
        .controlSize(.small)
        .padding(.horizontal, RiftDesign.Spacing.m)
        .padding(.vertical, RiftDesign.Spacing.s)
        .accessibilityElement(children: .contain)
    }

    // MARK: Totals

    private var totals: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.xs) {
            Picker("Show", selection: $mode) {
                ForEach(RiftTimelineMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            Text(summary(of: selectedSlots) ?? mode.emptyText)
                .font(.subheadline)
                .monospacedDigit()
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(isPartial(selectedSlots) ? partialReason : "")
        }
    }

    private var selectedSlots: ClosedRange<Int>? {
        guard let grid = traffic.grid, let range = query.selectedTimeRange else { return nil }
        return TimelineSelection(range, in: grid)?.slots
    }

    private var partialReason: String {
        mode == .traffic
            ? String(localized: "Some connections didn’t report their size.")
            : String(localized: "Some history is missing for this range.")
    }

    private func isPartial(_ slots: ClosedRange<Int>?) -> Bool {
        mode == .traffic ? traffic.total(in: slots).isPartial : decisions.coverage != .complete
    }

    /// The total of some slots, or of the whole range, or nil when it's empty.
    private func summary(of slots: ClosedRange<Int>?) -> String? {
        let text: String
        switch mode {
        case .traffic:
            let total = traffic.total(in: slots)
            guard total.sent > 0 || total.received > 0 else { return nil }
            text = String(localized: "\(amount(total.received)) received, \(amount(total.sent)) sent")
        case .decisions:
            let buckets = decisions.buckets.filter { bucket in
                guard let slots else { return true }
                return traffic.grid?.slot(containing: bucket.start).map(slots.contains) ?? false
            }
            let allowed = buckets.reduce(0) { $0 + $1.allowed }
            let blocked = buckets.reduce(0) { $0 + $1.denied }
            let unresolved = buckets.reduce(0) { $0 + $1.unresolved }
            let parts = [
                allowed > 0 ? String(localized: "\(allowed) allowed") : nil,
                blocked > 0 ? String(localized: "\(blocked) blocked") : nil,
                unresolved > 0 ? String(localized: "\(unresolved) with no rule") : nil,
            ].compactMap { $0 }
            guard !parts.isEmpty else { return nil }
            text = parts.joined(separator: ", ")
        }
        return isPartial(slots) ? String(localized: "At least \(text)") : text
    }

    /// Keeps the number and its unit on one line.
    private func amount(_ bytes: UInt64) -> String {
        RiftFormat.bytes(bytes).replacingOccurrences(of: " ", with: "\u{A0}")
    }

    // MARK: Chart

    private var chart: some View {
        Group {
            if let grid = traffic.grid {
                TimelineChart(
                    mode: mode,
                    data: mode == .traffic
                        ? TimelineChartData(traffic: traffic, grid: grid)
                        : TimelineChartData(decisions: decisions, grid: grid),
                    now: now,
                    isSelectable: !isMinimal,
                    summary: { summary(of: $0) },
                    query: $query
                )
            } else {
                Color.clear.frame(height: TimelineChart.barsHeight + TimelineChart.axisHeight)
            }
        }
        .frame(minWidth: 260, idealWidth: 260, maxWidth: .infinity)
    }

    // MARK: Range

    @ViewBuilder
    private var range: some View {
        if isMinimal {
            VStack(alignment: .trailing, spacing: RiftDesign.Spacing.xs) {
                Text("Connections aren’t saved")
                    .font(.subheadline)
                    .help("Rift keeps up to \(ControlPlaneController.minimalFlowLimit) recent connections for five minutes while this view is open.")
                Button("Keep History…") {
                    UserDefaults.standard.set(SettingsSection.history.rawValue, forKey: "settingsSection")
                    openSettings()
                }
            }
            .fixedSize()
        } else {
            VStack(alignment: .trailing, spacing: RiftDesign.Spacing.xs) {
                HStack(spacing: RiftDesign.Spacing.xs) {
                    Button { query.navigateTime(.previous, now: now, calendar: calendar) } label: {
                        Label("Earlier", systemImage: "chevron.left")
                    }
                    .disabled(!query.canNavigateBackward)
                    .help("Show the previous range")
                    Picker("Time Range", selection: Binding(get: { query.time }, set: { query.selectTimeFilter($0) })) {
                        ForEach(Self.ranges) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    Button { query.navigateTime(.next, now: now, calendar: calendar) } label: {
                        Label("Later", systemImage: "chevron.right")
                    }
                    .disabled(!query.canNavigateForward)
                    .help("Show the next range")
                }
                .labelStyle(.iconOnly)
                HStack(spacing: RiftDesign.Spacing.s) {
                    if let status = query.pausedText(now: now) {
                        Text(status)
                        Button("Show Live") { query.showNow() }.buttonStyle(.link)
                    }
                }
                .font(.subheadline)
                // The row keeps its height when the range stops being live.
                .frame(height: Self.lineHeight)
            }
            .fixedSize()
        }
    }
}

extension MonitorQueryState {
    /// Why nothing new appears, or nil while the range is live.
    func pausedText(now: Date) -> String? {
        if let pausedAt {
            let isToday = Calendar.autoupdatingCurrent.isDate(pausedAt, inSameDayAs: now)
            return String(localized: "Paused at \(pausedAt.formatted(date: isToday ? .omitted : .abbreviated, time: .shortened))")
        }
        return isViewingPast ? String(localized: "Past activity") : nil
    }
}
