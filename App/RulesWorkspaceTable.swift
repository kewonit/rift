import RiftControl
import SwiftUI

/// Every rule in one flat table, one row each.
struct RulesWorkspaceTable: View, Equatable {
    let model: RulesWorkspaceController
    @State private var support = RuleTableSupport.State()
    @AppStorage("rulesTableColumns") private var columns = TableColumnCustomization<RulePlace>()

    var body: some View {
        Table(
            of: RulePlace.self,
            selection: selection,
            sortOrder: sortOrder,
            columnCustomization: $columns
        ) {
            mainColumns
            optionalColumns
        } rows: {
            ForEach((0..<model.rows.count).map(RulePlace.init)) { place in
                TableRow(place).itemProvider { model.row(at: place.id).flatMap(model.dragItem) }
            }
        }
        .background(RuleTableSupport(
            model: model, state: support,
            changes: .init(
                rows: model.refreshCount, selected: model.selectedPlaces, reveal: model.revealCount, columns: columns
            )
        ))
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: Int.self) { places in
            RulesContextMenu(ids: model.ids(at: places), model: model)
        } primaryAction: { places in
            model.edit(model.ids(at: places))
        }
        .onKeyPress(.space) {
            guard !model.selection.isEmpty else { return .ignored }
            model.toggleEnabled(model.selection)
            return .handled
        }
        .onDeleteCommand(perform: model.editable(model.selection).isEmpty ? nil : { model.delete(model.selection) })
        .overlay { RulesEmptyState(model: model) }
        .task(id: model.showsTime) { await model.keepTime() }
#if DEBUG
        .onAppear {
            switch FixturePreviewOptions.ruleColumns {
            case "all": for id in Self.optionalColumnIDs { columns[visibility: id] = .visible }
            case "default": columns = TableColumnCustomization()
            default: break
            }
        }
#endif
    }

    /// Keeps a change to the page around it from updating every row.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.model === rhs.model }

    private var selection: Binding<Set<Int>> {
        Binding {
            model.selectedPlaces
        } set: { places in
            guard !support.isSelecting else { return }
            model.selection = model.ids(at: places)
        }
    }

    private var sortOrder: Binding<[RuleColumnSort]> {
        Binding {
            model.query.sort.map { RuleColumnSort($0.key, order: $0.order) }
        } set: { order in
            model.query.sort = order.map { RuleListSort($0.key, order: $0.order) }
        }
    }
}

/// Does what SwiftUI's table can't, on the AppKit table it draws with.
///
/// - Turns off measuring every row. Each one is a single line, and measuring
///   makes a filter that adds a few thousand rows take seconds.
/// - Selects rows that were never scrolled to. SwiftUI skips them, so a
///   selected rule would look unselected after sorting a long list.
/// - Scrolls to the selected rule when the list is sorted or filtered.
/// - Narrows the columns to fit. After a column is hidden, SwiftUI gives its
///   width to the others even if the table is already too wide to show them.
private struct RuleTableSupport: NSViewRepresentable {
    /// What makes the table need another look.
    struct Changes {
        let rows: Int
        let selected: Set<Int>
        let reveal: Int
        let columns: TableColumnCustomization<RulePlace>
    }

    final class State {
        /// The table reports every selection, also the ones made here. Those
        /// places may already hold other rules, so they're never read back.
        var isSelecting = false
    }

    let model: RulesWorkspaceController
    let state: State
    let changes: Changes

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        // The table has the new rows only after this update. The rules may
        // have loaded again by then, so the places are read when it runs.
        Task {
            state.isSelecting = true
            defer { state.isSelecting = false }
            view.update(rows: model.rows.count, selected: IndexSet(model.selectedPlaces), reveal: model.revealCount)
        }
    }

    final class Probe: NSView {
        private weak var table: NSTableView?
        private var revealed = 0
        private var shownColumns = 0

        /// This view is as wide as the part of the table that can be seen.
        override func setFrameSize(_ size: NSSize) {
            let changed = size.width != frame.width
            super.setFrameSize(size)
            if changed { Task { fitColumns() } }
        }

        private func fitColumns() {
            guard let table = findTable(), frame.width > 0, table.frame.width > frame.width + 1 else { return }
            table.sizeToFit()
            // Without this, the table keeps its old width and scrolls sideways.
            table.tile()
        }

        func update(rows: Int, selected: IndexSet, reveal: Int) {
            guard let table = findTable() else { return }
            let columns = table.tableColumns.count { !$0.isHidden }
            if columns != shownColumns {
                shownColumns = columns
                fitColumns()
            }
            // The table still has the rows from before. Another update follows.
            guard table.numberOfRows == rows else { return }
            if table.selectedRowIndexes != selected {
                table.selectRowIndexes(selected, byExtendingSelection: false)
            }
            if reveal != revealed {
                revealed = reveal
                if let first = selected.first { table.scrollRowToVisible(first) }
            }
        }

        /// The table is next to this view, under a parent they share.
        private func findTable() -> NSTableView? {
            if let table { return table }
            var parent = superview
            while let view = parent, table == nil {
                table = Self.table(in: view)
                parent = view.superview
            }
            table?.usesAutomaticRowHeights = false
            return table
        }

        private static func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.numberOfColumns > 1 { return table }
            for subview in view.subviews { if let table = table(in: subview) { return table } }
            return nil
        }
    }
}

/// What the page shows instead of rows.
private struct RulesEmptyState: View {
    let model: RulesWorkspaceController

    var body: some View {
        if !model.hasLoaded || model.isFindingRedundant {
            ProgressView().controlSize(.small)
        } else if !model.rows.isEmpty {
            EmptyView()
        } else if model.query.isFiltered, model.listed.total > 0 {
            ContentUnavailableView {
                Text("No Matching Rules")
            } description: {
                if let explanation { Text(explanation) }
            } actions: {
                Button("Clear Filters") { model.query.clearFilters() }
            }
        } else {
            ContentUnavailableView {
                Text("No Rules")
            } description: {
                if canHoldRules { Text("Drag rules to “\(model.title)” in the sidebar to add them.") }
            } actions: {
                if model.sidebarSelection == .all { Button("Add Rule…") { model.isAdding = true } }
            }
        }
    }

    private var canHoldRules: Bool {
        switch model.sidebarSelection {
        case .profile, .group: true
        case .all, .blocklist: false
        }
    }

    private var explanation: String? {
        switch model.query.filter {
        case .unused:
            String(localized: "Rift counts how often rules are used only while connection history is on, so it can only call a rule unused after that.")
        case .redundant:
            String(localized: "A rule is redundant when another rule already does the same for everything it covers.")
        default: nil
        }
    }
}
