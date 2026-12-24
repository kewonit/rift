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
    @State private var sortOrder = [KeyPathComparator(\ReviewRow.lastSeen, order: .reverse)]
    @AppStorage("reviewInspectorShown") private var inspectorShown = false
    @FocusState private var tableFocused: Bool
    @State private var pendingDecision: MonitorBulkDecision?
    /// The rows the open question is about.
    @State private var askedRows: Set<String> = []

    private var model: ReviewQueueModel { session.review }
    private var artworkStore: ApplicationArtworkStore { session.applicationArtwork }
    /// The rows as the table lists them.
    private var rows: [ReviewRow] { ReviewRows.sorted(model.rows, by: sortOrder) }
    private var selectedRows: [ReviewRow] { ReviewRows.rows(withIDs: selection, in: rows) }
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
            .modifier(BulkDecisionConfirmation(decision: $pendingDecision) { decision in
                model.apply(decision)
                selectNext(after: askedRows, addsRules: true)
            })
            // Undo brings rows back, and rules added elsewhere remove them.
            .onChange(of: session.controlPlane.ruleChanges.revision) { _, _ in
                Task { await model.refresh() }
            }
            .onChange(of: model.rows) { _, rows in keepSelection(in: rows) }
#if DEBUG
            .task { await FixturePreviewOptions.drive(model, selection: $selection, expanded: $expanded, decide: decide, notNow: notNow) }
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
                rows: rows, artworkStore: artworkStore, now: model.now,
                selection: $selection, expanded: $expanded, sortOrder: $sortOrder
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
            Text(ReviewNotNow.emptyMessage(
                hidesRows: model.hidesRows, isWatching: session.controlPlane.currentMode == .silentAllow
            ))
        } actions: {
            if session.controlPlane.currentMode == .silentAllow {
                Button("Switch to Ask Me") { session.setMode(.alert) }
            }
        }
    }

    // MARK: Decisions

    /// One row is decided at once. Several ask first, however it was started,
    /// and so does an app that needs a rule for each address.
    private func decide(_ action: FilterAction) {
        let rows = selectedRows
        guard canDecide, let first = rows.first else { return }
        let decided = selection
        if rows.count == 1, model.decide(action, first) {
            selectNext(after: decided, addsRules: true)
        } else if let decision = ReviewRows.decision(action, for: rows) {
            askedRows = decided
            pendingDecision = decision
        } else {
            model.reportUndecided(first.app)
        }
    }

    private func notNow() {
        guard canDecide else { return }
        let hidden = selection
        model.dismiss(selectedRows)
        selectNext(after: hidden, addsRules: false)
    }

    /// Selects the next row, so a list can be worked through with one key.
    private func selectNext(after ids: Set<String>, addsRules: Bool) {
        selection = ReviewRows.selection(afterDeciding: ids, in: rows, addsRules: addsRules).map { [$0] } ?? []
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
                .help(ReviewNotNow.help(for: selectedRows))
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
        let rows = ReviewRows.rows(withIDs: ids, in: rows)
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
                NSPasteboard.general.setString(ReviewRows.copyText(rows), forType: .string)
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
