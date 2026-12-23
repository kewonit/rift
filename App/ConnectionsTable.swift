import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// The connections grouped by app, server, domain or country.
struct ConnectionsTable: View {
    @Bindable var feed: MonitorFeed
    let artworkStore: ApplicationArtworkStore
    @AppStorage(ConnectionsColumnStorage.key("connectionsColumns"))
    private var columns: TableColumnCustomization<MonitorHierarchyNode>

    var body: some View {
        Table(
            feed.hierarchy, children: \.children, selection: feed.tableSelection,
            sortOrder: feed.tableSort, columnCustomization: $columns
        ) {
            TableColumn(title, sortUsing: ConnectionsTableSorting.comparator(.name)) { node in
                ConnectionNameCell(node: node, artworkStore: artworkStore)
            }
            .width(min: 130, ideal: 300)
            .customizationID("name")
            .disabledCustomizationBehavior(.visibility)
            ConnectionsColumns.shared(now: feed.now)
            TableColumn("Count", sortUsing: ConnectionsTableSorting.comparator(.count)) { node in
                Text(RiftFormat.count(node.aggregate.flowCount)).monospacedDigit()
            }
            .width(min: 40, ideal: 50, max: 80)
            .alignment(.trailing)
            .customizationID("count")
            .defaultVisibility(.hidden)
        }
        .modifier(ConnectionsTableBehavior(feed: feed))
        .modifier(FirstSeenColumn(feed: feed, isVisible: columns[visibility: ConnectionsColumns.firstSeen] == .visible))
        .modifier(ConnectionsColumnStorage.Preview(columns: $columns))
    }

    private var title: LocalizedStringKey {
        switch feed.query.lens {
        case .application, .ungrouped: "App or Server"
        case .hostname: "Server or App"
        case .domain: "Domain or App"
        case .country: "Country or App"
        }
    }
}

/// An app with its icon, or a server. Servers shorten from the front, because
/// the end of a name says who runs it.
private struct ConnectionNameCell: View {
    let node: MonitorHierarchyNode
    let artworkStore: ApplicationArtworkStore

    var body: some View {
        HStack(spacing: RiftDesign.Spacing.xs + 2) {
            if node.kind == .application || node.kind == .helper {
                ApplicationIdentityIcon(
                    identity: node.presentationIdentity,
                    fallbackSystemName: node.kind == .helper ? "gearshape.2" : "app.dashed",
                    size: 16, artworkStore: artworkStore
                )
                ApplicationNameText(identity: node.presentationIdentity, fallback: node.title, artworkStore: artworkStore)
                    .lineLimit(1)
            } else {
                Text(node.title).lineLimit(1).truncationMode(.head).layoutPriority(1).help(node.title)
            }
            if let subtitle = node.subtitle {
                Text(subtitle).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        // One element, so VoiceOver reads the name once.
        .accessibilityElement(children: .combine)
    }
}

/// Selection, menus and holding still, the same for both tables.
struct ConnectionsTableBehavior: ViewModifier {
    @Bindable var feed: MonitorFeed

    func body(content: Content) -> some View {
        content
            .alternatingRowBackgrounds(.disabled)
            .contextMenu(forSelectionType: String.self) { ids in
                ConnectionsContextMenu(
                    feed: feed, nodes: MonitorSelectionResolver.nodes(withIDs: ids, in: feed.hierarchy)
                )
            }
            .onCopyCommand {
                feed.copyText(for: feed.selectedNodes).map { [NSItemProvider(object: $0 as NSString)] } ?? []
            }
            .onContinuousHover { phase in
                if case let .active(point) = phase { feed.pointerMoved(to: point) } else { feed.pointerMoved(to: nil) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                feed.leftWindow()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                feed.hold(\.menuIsOpen, true)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                feed.hold(\.menuIsOpen, false)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSScrollView.willStartLiveScrollNotification)) { _ in
                feed.hold(\.isScrolling, true)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didEndLiveScrollNotification)) { _ in
                feed.hold(\.isScrolling, false)
            }
            .overlay {
                if feed.hierarchy.isEmpty, !feed.loading { ConnectionsEmptyState(feed: feed) }
            }
    }
}

/// Loads first connections from history only while the column shows them.
struct FirstSeenColumn: ViewModifier {
    let feed: MonitorFeed
    let isVisible: Bool

    func body(content: Content) -> some View {
        content.onChange(of: isVisible, initial: true) { _, visible in feed.wantsFirstSeen = visible }
    }
}

extension MonitorFeed {
    var tableSelection: Binding<Set<String>> {
        Binding(get: { self.selection }, set: { self.select($0) })
    }

    var tableSort: Binding<[ConnectionsTableSorting.Comparator]> {
        Binding(
            get: { [ConnectionsTableSorting.comparator(self.sort.column, ascending: self.sort.ascending)] },
            set: { if let sort = ConnectionsTableSorting.sort(for: $0) { self.sort = sort } }
        )
    }
}

/// Where the shown columns, their order and widths are kept between launches.
enum ConnectionsColumnStorage {
    static func key(_ name: String) -> String {
#if DEBUG
        // Previews share a settings file, so each layout has its own key.
        if FixturePreviewOptions.showsEveryColumn { return name + ".preview-all" }
#endif
        return name
    }

    /// Shows the optional columns in a preview that asks for them.
    struct Preview: ViewModifier {
        @Binding var columns: TableColumnCustomization<MonitorHierarchyNode>

        func body(content: Content) -> some View {
#if DEBUG
            content.onAppear {
                guard FixturePreviewOptions.showsEveryColumn else { return }
                for id in ["count", "rule", ConnectionsColumns.firstSeen] { columns[visibility: id] = .visible }
            }
#else
            content
#endif
        }
    }
}

/// The menu for the rows under the pointer: every selected row, or the one
/// that was clicked.
private struct ConnectionsContextMenu: View {
    let feed: MonitorFeed
    let nodes: [MonitorHierarchyNode]

    var body: some View {
        if !nodes.isEmpty {
            let canDecide = feed.applyingEventID == nil && nodes.contains(where: feed.canDecide)
            Button("Allow…") { feed.decide(.allow, nodes) }.disabled(!canDecide)
            Button("Block…") { feed.decide(.deny, nodes) }.disabled(!canDecide)
            Divider()
            if nodes.count == 1 { one(nodes[0]) }
            Button("Copy") { copy(feed.copyText(for: nodes)) }
        }
    }

    @ViewBuilder
    private func one(_ node: MonitorHierarchyNode) -> some View {
        if let search = ConnectionFocus.search(for: node) {
            Button(ConnectionFocus.title(for: node)) { feed.query.search = search }
        }
        Button("Show Rule") { feed.showRules(for: node) }.disabled(node.ruleCoverage.ruleIDs.isEmpty)
        if feed.canHide(node) {
            Button("Hide Connections Like This") { feed.hideConnections(like: node) }
                .disabled(feed.applyingEventID != nil)
                .help("Leaves this app’s connections to this server out of the Map and history. They’re still filtered.")
        }
        Divider()
        if let name = feed.rows(in: node).first?.event.flow.observedHostname?.ascii, node.kind != .application {
            Button("Copy Server Name") { copy(name) }
        }
    }

    private func copy(_ text: String?) {
        guard let text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
