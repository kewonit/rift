import RiftControl
import SwiftUI

/// The toolbar of the Rules page: which rules to list, then what to do with
/// the selected ones.
struct RulesToolbar: ToolbarContent {
    @Bindable var model: RulesWorkspaceController

    var body: some ToolbarContent {
        let editable = model.selectedRows.count(where: \.isEditable)
        ToolbarItem(placement: .primaryAction) { showMenu }
        // Symbols, because names here leave no room for the search field.
        ToolbarItem(placement: .primaryAction) {
            Button("Add Rule", systemImage: "plus") { model.isAdding = true }
                .help("Add a rule")
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Edit", systemImage: "pencil") { model.edit(model.selection) }
                .disabled(editable == 0)
                .help(editable > 1 ? "Change the selected rules together" : "Edit the selected rule")
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Delete", systemImage: "trash") { model.delete(model.selection) }
                .disabled(editable == 0)
                .help("Delete the selected rules")
        }
        ToolbarItem(placement: .primaryAction) { moreMenu }
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        ToolbarItem(placement: .primaryAction) {
            Button("Inspector", systemImage: "sidebar.right") { model.showsInspector.toggle() }
                .help(model.showsInspector ? "Hide the inspector" : "Show the inspector")
        }
    }

    private var showMenu: some View {
        Picker("Show", selection: $model.query.filter) {
            ForEach(RuleListFilter.common) { Text($0.title).tag($0) }
            Divider()
            ForEach(RuleListFilter.others) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .help("Choose which rules to show")
    }

    private var moreMenu: some View {
        Menu("More", systemImage: "ellipsis") {
            Button("Import Rules…") { Task { await model.chooseRulesToImport() } }
            RuleExportCommands(ids: model.selection, model: model)
                .disabled(!model.canExport(model.selection))
            Button("Subscribe to Rule Group…") { model.isSubscribing = true }
            Divider()
            Button(model.selectedRows.contains { $0.isEditable && !model.isEnabled($0) } ? "Turn On" : "Turn Off") {
                model.toggleEnabled(model.selection)
            }
            .disabled(!model.selectedRows.contains(where: \.isEditable))
            Button("Duplicate") {
                if let row = model.selectedRows.only { Task { await model.duplicate(row.id) } }
            }
            .disabled(model.selectedRows.only?.isEditable != true)
            Button("Make Permanent") {
                Task { await model.makePermanent(Set(model.selectedRows.filter(\.canBeMadePermanent).map(\.id))) }
            }
            .disabled(!model.selectedRows.contains(where: \.canBeMadePermanent))
            Divider()
            Toggle("Sort by Precedence", isOn: $model.query.sortsByPrecedence)
                .help("Lists the rule that wins first when several rules match a connection")
            if case .group(let id) = model.sidebarSelection {
                RuleGroupSubscriptionMenu(groupID: id, model: model)
            }
        }
        .menuIndicator(.hidden)
        .help("More")
    }
}

extension RuleListRow {
    var canBeMadePermanent: Bool { isEditable && rule.expiresAt != nil }
}
