import RiftControl
import SwiftUI

/// Every connection on its own row, with a column for the app and one for the
/// server. It follows the same search, filters and sorting as the groups.
struct ConnectionLogView: View {
    @Bindable var feed: MonitorFeed
    let artworkStore: ApplicationArtworkStore
    @AppStorage(ConnectionsColumnStorage.key("connectionsLogColumns"))
    private var columns: TableColumnCustomization<MonitorHierarchyNode>

    var body: some View {
        Table(
            feed.hierarchy, selection: feed.tableSelection,
            sortOrder: feed.tableSort, columnCustomization: $columns
        ) {
            TableColumn("App", sortUsing: ConnectionsTableSorting.comparator(.app)) { node in
                HStack(spacing: RiftDesign.Spacing.xs + 2) {
                    ApplicationIdentityIcon(
                        identity: node.presentationIdentity, fallbackSystemName: "app.dashed",
                        size: 16, artworkStore: artworkStore
                    )
                    ApplicationNameText(
                        identity: node.presentationIdentity, fallback: node.appLabel, artworkStore: artworkStore
                    )
                    .lineLimit(1)
                }
            }
            .width(min: 90, ideal: 130, max: 240)
            .customizationID("app")
            .disabledCustomizationBehavior(.visibility)
            TableColumn("Server", sortUsing: ConnectionsTableSorting.comparator(.name)) { node in
                HStack(spacing: RiftDesign.Spacing.xs + 2) {
                    Text(node.title).lineLimit(1).truncationMode(.head).layoutPriority(1).help(node.title)
                    if let subtitle = node.subtitle {
                        Text(subtitle).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .width(min: 130, ideal: 280)
            .customizationID("server")
            .disabledCustomizationBehavior(.visibility)
            ConnectionsColumns.shared(now: feed.now)
        }
        .modifier(ConnectionsTableBehavior(feed: feed))
        .modifier(FirstSeenColumn(feed: feed, isVisible: columns[visibility: ConnectionsColumns.firstSeen] == .visible))
        .modifier(ConnectionsColumnStorage.Preview(columns: $columns))
    }
}
