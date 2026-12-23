import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// The Review page: apps that connected with no rule and alerts nobody
/// answered, to allow, block or leave for later.
struct ReviewView: View {
    @Bindable var session: AppSession
    @State private var selection: Set<String> = []
    @State private var expanded: Set<String> = []
    @AppStorage("reviewInspectorShown") private var inspectorShown = false
    @FocusState private var tableFocused: Bool

    private var model: ReviewQueueModel { session.review }
    private var artworkStore: ApplicationArtworkStore { session.applicationArtwork }
    private var selectedRows: [ReviewRow] { ReviewRows.rows(withIDs: selection, in: model.rows) }
    private var canDecide: Bool { !selection.isEmpty && !model.isApplying }

    var body: some View {
        content
            .riftPage()
            .inspector(isPresented: $inspectorShown) {
                inspector.inspectorColumnWidth(min: 260, ideal: 300, max: 380)
            }
            .navigationTitle("Review")
            .navigationSubtitle(model.rows.isEmpty ? "" : String(localized: "Last 7 days"))
            .toolbar { toolbar }
            .task { await model.refresh() }
            // Undo brings rows back, and rules added elsewhere remove them.
            .onChange(of: session.controlPlane.ruleChanges.revision) { _, _ in
                Task { await model.refresh() }
            }
            .onChange(of: model.rows) { _, rows in keepSelection(in: rows) }
#if DEBUG
            .task { await FixturePreviewOptions.drive(model, selection: $selection, expanded: $expanded) }
#endif
    }

    @ViewBuilder
    private var content: some View {
        if !model.loaded {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.rows.isEmpty {
            empty
        } else {
            ReviewTable(
                rows: model.rows, artworkStore: artworkStore, now: model.now,
                selection: $selection, expanded: $expanded
            )
            .focused($tableFocused)
            .onKeyPress(characters: CharacterSet(charactersIn: "abnABN"), phases: .down) { press in
                guard press.modifiers.subtracting([.shift, .capsLock]).isEmpty, canDecide else { return .ignored }
                switch press.characters.lowercased() {
                case "a": decide(.allow)
                case "b": decide(.deny)
                default: notNow()
                }
                return .handled
            }
            .contextMenu(forSelectionType: String.self) { ids in menu(for: ids) }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Nothing to Review", systemImage: "checkmark.circle")
        } description: {
            if session.controlPlane.currentMode == .silentAllow {
                Text("Every app that connected has a rule. To be asked about new connections, switch to Ask Me.")
            } else {
                Text("Every app that connected has a rule.")
            }
        } actions: {
            if session.controlPlane.currentMode == .silentAllow {
                Button("Switch to Ask Me") { session.setMode(.alert) }
            }
        }
    }

    // MARK: Decisions

    private func decide(_ action: FilterAction) { act(addsRules: true) { model.decide(action, $0) } }

    private func notNow() { act(addsRules: false, model.dismiss) }

    /// Acts on the selected rows and selects the next one, so a list can be
    /// worked through with one key.
    private func act(addsRules: Bool, _ action: ([ReviewRow]) -> Void) {
        let rows = selectedRows
        guard !rows.isEmpty else { return }
        action(rows)
        selection = ReviewRows.selection(afterDeciding: selection, in: model.rows, addsRules: addsRules)
            .map { [$0] } ?? []
        tableFocused = true
    }

    /// Drops rows that have left the list from the selection.
    private func keepSelection(in rows: [ReviewRow]) {
        let present = rows.reduce(into: Set<String>()) { ids, row in
            ids.insert(row.id)
            ids.formUnion((row.children ?? []).map(\.id))
        }
        if !selection.isSubset(of: present) { selection.formIntersection(present) }
    }

    // MARK: Toolbar and menu

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            RiftDecisionButtons(decide: canDecide ? { decide($0) } : nil, hasKeys: true)
            Button("Not Now", action: notNow)
                .disabled(!canDecide)
                .help("Hide the selected rows until they connect to a new server (N)")
        }
        ToolbarItem(placement: .primaryAction) {
            Button { inspectorShown.toggle() } label: {
                Label(inspectorShown ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right")
            }
            .help(inspectorShown ? "Hide the inspector" : "Show the inspector")
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<String>) -> some View {
        let rows = ReviewRows.rows(withIDs: ids, in: model.rows)
        if !rows.isEmpty {
            Group {
                Button("Allow") { selection = ids; decide(.allow) }
                Button("Block") { selection = ids; decide(.deny) }
                Button("Not Now") { selection = ids; notNow() }
            }
            .disabled(model.isApplying)
            Divider()
            if rows.count == 1 {
                Button("Show on Map") { showOnMap(rows[0]) }
            }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(rows.map { "\($0.app) → \($0.server)" }.joined(separator: "\n"), forType: .string)
            }
        }
    }

    /// Opens the Map searched to this app.
    private func showOnMap(_ row: ReviewRow) {
        let name = MonitorQuery.identityLabel(row.identity).replacingOccurrences(of: "\"", with: "")
        session.requestedMapSearch = "app:\"\(name)\""
        session.destination = .liveMap
    }

    // MARK: Inspector

    @ViewBuilder
    private var inspector: some View {
        let connections = selectedRows.flatMap(\.connections)
        if connections.isEmpty {
            Text("No Selection")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ConnectionInspectorView(
                nodes: nodes(for: connections), rows: connections, artworkStore: artworkStore, now: model.now,
                showRules: { _ in }
            )
        }
    }

    /// The latest connection to each server, in the form the inspector shows.
    private func nodes(for connections: [MonitorEventRow]) -> [MonitorHierarchyNode] {
        let isApp = selectedRows.count == 1 && selectedRows[0].kind == .app
        return MonitorHierarchyBuilder.build(
            connections.map { MonitorDisplayRow(source: $0, primary: "", secondary: "") },
            lens: isApp ? .application : .ungrouped, coverages: [:]
        )
    }
}
