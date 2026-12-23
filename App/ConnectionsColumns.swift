import RiftControl
import SwiftUI

/// The columns the grouped and ungrouped connection tables share. The last
/// ones start hidden. Right-click the header to show them.
@MainActor
enum ConnectionsColumns {
    typealias Comparator = ConnectionsTableSorting.Comparator

    static let firstSeen = "firstSeen"

    /// Room for “United States” in the app's language, the most common long name.
    private static let countryWidth = max(90, RiftColumnWidth.fitting(
        [Locale.autoupdatingCurrent.localizedString(forRegionCode: "US") ?? ""]
    ) + 4)

    @TableColumnBuilder<MonitorHierarchyNode, Comparator>
    static func shared(now: Date) -> some TableColumnContent<MonitorHierarchyNode, Comparator> {
        TableColumn("Country", sortUsing: ConnectionsTableSorting.comparator(.country)) { node in
            OptionalText(node.country)
        }
        .width(min: countryWidth, ideal: countryWidth + 14, max: countryWidth + 70)
        .customizationID("country")
        TableColumn("Decision", sortUsing: ConnectionsTableSorting.comparator(.decision)) { node in
            DecisionText(word: node.decisionWord)
        }
        .width(min: 108, ideal: 112, max: 130)
        .customizationID("decision")
        TableColumn("Received", sortUsing: ConnectionsTableSorting.comparator(.received)) { node in
            RiftBytesText(bytes: node.aggregate.bytesInbound, partial: node.aggregate.coverage != .complete)
        }
        .width(min: 58, ideal: 70, max: 90)
        .alignment(.trailing)
        .customizationID("received")
        TableColumn("Sent", sortUsing: ConnectionsTableSorting.comparator(.sent)) { node in
            RiftBytesText(bytes: node.aggregate.bytesOutbound, partial: node.aggregate.coverage != .complete)
        }
        .width(min: 58, ideal: 70, max: 90)
        .alignment(.trailing)
        .customizationID("sent")
        TableColumn("Last Seen", sortUsing: ConnectionsTableSorting.comparator(.lastSeen)) { node in
            RelativeTimeText(date: node.aggregate.lastSeen, now: now)
        }
        .width(min: 78, ideal: 88, max: 120)
        .customizationID("lastSeen")
        TableColumn("Rule", sortUsing: ConnectionsTableSorting.comparator(.rule)) { node in
            OptionalText(node.ruleWord)
        }
        .width(min: 44, ideal: 52, max: 90)
        .customizationID("rule")
        .defaultVisibility(.hidden)
        TableColumn("First Seen", sortUsing: ConnectionsTableSorting.comparator(.firstSeen)) { node in
            RelativeTimeText(date: node.firstSeen, now: now)
        }
        .width(min: 78, ideal: 88, max: 120)
        .customizationID(firstSeen)
        .defaultVisibility(.hidden)
    }
}

/// A word, or a dash when there's nothing to say.
private struct OptionalText: View {
    let text: String?

    init(_ text: String?) { self.text = text }

    var body: some View {
        Text(text ?? "—")
            .foregroundStyle(text == nil ? .secondary : .primary)
            .lineLimit(1)
            .help(text ?? "")
            .accessibilityLabel(text ?? String(localized: "Unknown"))
    }
}

/// The decision in a word, with a small red mark when something was blocked.
struct DecisionText: View {
    let word: MonitorDecisionWord

    var body: some View {
        HStack(spacing: RiftDesign.Spacing.xs) {
            Text(word.title).lineLimit(1)
            if word.isBlocked {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .accessibilityHidden(true)
            }
        }
    }
}

/// "5 min. ago", from the feed's clock rather than a timer in every row.
struct RelativeTimeText: View {
    let date: Date
    let now: Date

    var body: some View {
        Text(Self.text(for: date, now: now)).lineLimit(1)
    }

    /// The clock ticks once a second, so a new row can be slightly ahead of it.
    @MainActor
    static func text(for date: Date, now: Date) -> String {
        formatter.localizedString(for: min(date, now), relativeTo: now)
    }

    @MainActor private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.dateTimeStyle = .named
        return formatter
    }()
}
