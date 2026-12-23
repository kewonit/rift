import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// The connections pane under the map: a bar with the count, grouping and
/// filters, over the table.
struct ConnectionsPanel: View {
    @Bindable var feed: MonitorFeed
    let artworkStore: ApplicationArtworkStore
    let timelineShown: Bool

    var body: some View {
        VStack(spacing: 0) {
            ConnectionsBar(feed: feed, timelineShown: timelineShown)
            Divider()
            if feed.query.lens == .ungrouped {
                ConnectionLogView(feed: feed, artworkStore: artworkStore)
            } else {
                ConnectionsTable(feed: feed, artworkStore: artworkStore)
            }
            if feed.hasMore {
                Divider()
                Button("Show More Connections") { feed.loadMore() }
                    .controlSize(.small)
                    .padding(.vertical, RiftDesign.Spacing.s)
            }
        }
        .background(SearchFieldHelp(text: Self.searchHelp))
        .modifier(BulkDecisionConfirmation(decision: $feed.pendingBulkDecision, apply: feed.apply))
#if DEBUG
        .task { await FixturePreviewOptions.drive(feed) }
#endif
    }

    private static var searchHelp: String {
        String(localized: """
        Search by app, server, country or address. To search one field, use \
        app:, process:, host:, domain:, ip:, port:, proto:, country:, decision: or direction:. \
        For example, app:Safari port:443
        """)
    }
}

/// Asks once before several rows are allowed or blocked, on the Map and the
/// Review page.
struct BulkDecisionConfirmation: ViewModifier {
    @Binding var decision: MonitorBulkDecision?
    let apply: (MonitorBulkDecision) -> Void
    @State private var keyMonitor: Any?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            decision?.title ?? "",
            isPresented: Binding(get: { decision != nil }, set: { if !$0 { decision = nil } }),
            titleVisibility: .visible,
            presenting: decision
        ) { decision in
            Button(decision.verb) { apply(decision) }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { decision in
            Text(decision.message)
        }
        .onChange(of: decision != nil) { _, isOpen in isOpen ? ignoreHeldKeys() : stopIgnoringHeldKeys() }
        .onDisappear(perform: stopIgnoringHeldKeys)
    }

    /// Return confirms only when it's pressed while the dialog is open, not
    /// when it's still held down from before.
    private func ignoreHeldKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { $0.isARepeat ? nil : $0 }
    }

    private func stopIgnoringHeldKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

/// How many connections show, how they're grouped, and which filters are on.
private struct ConnectionsBar: View {
    @Bindable var feed: MonitorFeed
    let timelineShown: Bool

    var body: some View {
        HStack(spacing: RiftDesign.Spacing.m) {
            Text(feed.displayedCount == 1 ? "1 connection" : "\(RiftFormat.count(feed.displayedCount)) connections")
                .monospacedDigit()
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Picker("Group", selection: $feed.query.lens) {
                ForEach(MonitorLens.allCases) { Text($0.groupTitle).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Group connections")
            ConnectionsFilterMenu(feed: feed)
            if let filters {
                Text(filters)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(filters)
                Button("Clear") { feed.query.clearFilters(keepsTime: timelineShown) }
                    .help("Turn off these filters")
            }
            Spacer(minLength: 0)
            if feed.loading { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, RiftDesign.Spacing.m)
        .padding(.vertical, RiftDesign.Spacing.xs + 2)
    }

    private var filters: String? {
        MonitorFilterSummary.text(for: feed.query, now: feed.now, timelineShown: timelineShown) {
            Locale.autoupdatingCurrent.localizedString(forRegionCode: $0)
        }
    }
}

private struct ConnectionsFilterMenu: View {
    @Bindable var feed: MonitorFeed

    var body: some View {
        Menu("Filter") {
            Picker("Decision", selection: $feed.query.decision) {
                ForEach(MonitorDecisionFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Toggle("New Today", isOn: Binding(
                get: { feed.query.newToday }, set: { feed.query.showOnlyNewToday($0) }
            ))
            .disabled(feed.isMinimal)
            .help("Servers an app connected to for the first time today")
            Divider()
            Picker("Direction", selection: $feed.query.direction) {
                ForEach(MonitorDirectionFilter.allCases) { Text($0.title).tag($0) }
            }
            Picker("Network", selection: $feed.query.locality) {
                ForEach(MonitorLocalityFilter.allCases) { Text($0.title).tag($0) }
            }
            Picker("Owner", selection: $feed.query.owner) {
                ForEach(MonitorOwnerFilter.allCases) { Text($0.title).tag($0) }
            }
        }
        .fixedSize()
        .help("Filter connections")
    }
}

/// Says why the list is empty, because each reason has a different next step.
struct ConnectionsEmptyState: View {
    @Bindable var feed: MonitorFeed

    private var isFiltered: Bool {
        !feed.query.search.isEmpty
            || MonitorFilterSummary.text(for: feed.query, now: feed.now, countryName: { $0 }) != nil
    }

    var body: some View {
        if !feed.session.protectionStatus.canShowActivity {
            ContentUnavailableView {
                Label("No Connections", systemImage: "network.slash")
            } description: {
                Text("Rift can’t see connections until the network filter is on.")
            } actions: {
                Button("Show Status") { feed.session.destination = .health }
            }
        } else if isFiltered {
            ContentUnavailableView {
                Label("No Matches", systemImage: "magnifyingglass")
            } description: {
                Text("No connections match your search and filters.")
            } actions: {
                Button("Clear Search and Filters") { feed.query.clearExcludingFilters() }
            }
        } else if feed.isMinimal {
            ContentUnavailableView(
                "No Connections",
                systemImage: "network",
                description: Text("New connections appear while this window is open. They aren’t saved.")
            )
        } else {
            ContentUnavailableView(
                "No Connections",
                systemImage: "network",
                description: Text("Nothing connected in this time range.")
            )
        }
    }
}

/// Sets the toolbar search field's tooltip, which `searchable` has no way to do.
private struct SearchFieldHelp: NSViewRepresentable {
    let text: String

    final class Probe: NSView {
        var text = ""

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The toolbar gets its items after the page's views are in the window.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                self?.apply()
            }
        }

        private func apply() {
            guard let window else { return }
            let field = window.toolbar?.items.lazy.compactMap { ($0 as? NSSearchToolbarItem)?.searchField }.first
                ?? window.contentView?.superview.flatMap(Self.searchField)
            field?.toolTip = text
        }

        private static func searchField(in view: NSView) -> NSSearchField? {
            if let field = view as? NSSearchField { return field }
            return view.subviews.lazy.compactMap { searchField(in: $0) }.first
        }
    }

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.text = text
        return view
    }

    func updateNSView(_ view: Probe, context: Context) { view.text = text }
}

extension MonitorEventRow {
    /// One line describing the connection, for pasting into a note or report.
    var copyDescription: String {
        let flow = event.flow
        let result = event.outcome == .blocked ? "blocked" : "allowed"
        let protocolLabel = MonitorQuery.protocolLabel(self)
        let parts = [
            MonitorQuery.applicationLabel(self),
            flow.direction == .incoming ? "←" : "→",
            MonitorQuery.endpointLabel(self),
            "(\(protocolLabel), \(result), \(event.occurredAt.formatted(date: .abbreviated, time: .standard)))",
        ]
        return DisplaySanitizer.plainText(parts.joined(separator: " "))
    }

    /// The decision as the menu bar shows it.
    var decision: RiftDecision {
        if event.outcome == .blocked { return .denied }
        return switch event.cause {
        case .rule, .yourAnswer: .allowed
        case .alertTimedOut, .alertUnavailable: .timedOut
        case .mode, .noActiveRules: .byDefault
        }
    }
}
