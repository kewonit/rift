import RiftControl
import RiftCore
import SwiftUI

/// The Rules page: every rule in a table, and the selected one in the inspector.
struct RulesWorkspaceView: View {
    @Bindable var model: RulesWorkspaceController
    @Environment(AppSession.self) private var session
    @FocusState private var searchFocused: Bool

    // The modifiers are split across several properties so each one
    // type-checks quickly; one long chain is too slow for the compiler.
    var body: some View {
        withSheets
            .confirmationDialog(model.deletion.title, isPresented: $model.isConfirmingDelete, titleVisibility: .visible) {
                Button(model.deletion.button, role: .destructive) { model.confirmDelete() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(model.deletion.message)
            }
            .confirmationDialog(importTitle, isPresented: isImporting, titleVisibility: .visible) {
                Button("Import") { model.confirmImport() }
                Button("Cancel", role: .cancel) { model.pendingImport = nil }
            } message: {
                Text(model.pendingImport?.summary ?? "")
            }
            .modifier(RuleUndoSupport(isEditingText: searchFocused))
    }

    @ViewBuilder
    private var content: some View {
        if model.hasLoaded || !model.loadFailed {
            VStack(spacing: 0) {
                RulesMessageBar(model: model)
                RulesWorkspaceTable(model: model).equatable()
            }
        } else {
            RulesUnavailableView(model: model)
        }
    }

    private var page: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .riftPage()
            .inspector(isPresented: $model.showsInspector) {
                inspector.inspectorColumnWidth(min: 240, ideal: 280, max: 360)
            }
            .navigationTitle(model.title)
            .navigationSubtitle(subtitle)
            .toolbar { RulesToolbar(model: model) }
            .searchable(text: $model.search, placement: .toolbar, prompt: "Search")
            .searchFocused($searchFocused)
            .focusedSceneValue(\.findRules) { searchFocused = true }
            .focusedSceneValue(\.rulePage, RulePageActions(
                newRule: { model.isAdding = true },
                importRules: { Task { await model.chooseRulesToImport() } },
                exportRules: model.canExport(model.selection) ? { Task { await model.export(model.selection) } } : nil,
                subscribe: { model.isSubscribing = true }
            ))
    }

    private var withSheets: some View {
        page
            .sheet(isPresented: $model.isAdding) {
                ManualRuleEditorView(
                    identities: model.identityChoices,
                    groups: model.groups,
                    profiles: model.profiles,
                    previewEnvironment: model.previewEnvironment,
                    artworkStore: model.artworkStore
                ) { draft in await model.create(draft) }
            }
            .sheet(item: $model.editing) { row in
                ManualRuleEditorView(
                    initial: row.rule,
                    identities: model.identityChoices,
                    groups: model.groups,
                    profiles: model.profiles,
                    previewEnvironment: model.previewEnvironment,
                    artworkStore: model.artworkStore
                ) { draft in await model.edit(row.id, draft: draft) }
            }
            .sheet(isPresented: $model.bulkEditing) {
                RuleBulkEditSheet(rules: model.bulkEditRules) { edit in await model.saveBulkEdit(edit) }
            }
            .sheet(isPresented: $model.isSubscribing) {
                RuleGroupSubscribeSheet { message, group in
                    Task {
                        await model.reload()
                        model.sidebarSelection = .group(group)
                        model.controlPlane.actionResults.post(message)
                    }
                }
            }
            .environment(\.filterSupportsExtendedRules, session.isUIFixture || model.controlPlane.filterSupportsExtendedPolicy)
            .task {
                if session.requestedRuleIDs.isEmpty { await model.pageAppeared() } else { await showRequestedRules() }
#if DEBUG
                if session.isUIFixture { model.applyPreviewOptions() }
#endif
            }
            .onChange(of: model.search) { _, value in session.savedRulesSearch = value }
            .onChange(of: model.controlPlane.desiredPolicyTuple) { _, _ in Task { await model.reload() } }
            .onChange(of: model.controlPlane.activePolicyTuple) { _, _ in Task { await model.reload() } }
            .onChange(of: session.requestedRuleIDs) { _, _ in Task { await showRequestedRules() } }
    }

    @ViewBuilder
    private var inspector: some View {
        if let row = model.selectedRows.only, let servers = row.blocklistServers {
            RuleBlocklistInspector(row: row, servers: servers, blocklists: model.blocklists)
        } else if let row = model.selectedRows.only {
            RuleInspectorView(
                row: row.value,
                groups: model.groups,
                profiles: model.profiles,
                blocklists: model.blocklists,
                artworkStore: model.artworkStore,
                actions: !row.isEditable ? nil : RuleInspectorActions(
                    edit: { model.edit([row.id]) },
                    setEnabled: { model.setEnabled($0, [row.id]) },
                    makePermanent: { Task { await model.makePermanent([row.id]) } },
                    delete: { model.delete([row.id]) }
                )
            )
        } else {
            Text(model.selection.isEmpty
                ? String(localized: "No Selection") : String(localized: "\(model.selection.count) Rules Selected"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// “42 rules”, and for a subscribed group when it was last checked.
    private var subtitle: String {
        guard model.hasLoaded else { return "" }
        let count = model.listed.count
        guard let checked = model.subscription?.lastCheckedAt else { return count }
        return RulePlainLanguage.ruleCount(count, checkedAt: checked, now: model.now)
    }

    private var isImporting: Binding<Bool> {
        Binding(get: { model.pendingImport != nil }, set: { if !$0 { model.pendingImport = nil } })
    }

    private var importTitle: String {
        String(localized: "Import \(model.pendingImport?.plan.rules.count ?? 0) rules?")
    }

    private func showRequestedRules() async {
        let ids = session.requestedRuleIDs
        guard !ids.isEmpty else { return }
        if await model.focusRuleIDsAfterReload(ids) != .loadFailed { session.requestedRuleIDs = [] }
    }
}

/// The page before the rules could be loaded once.
private struct RulesUnavailableView: View {
    let model: RulesWorkspaceController
    @Environment(AppSession.self) private var session

    var body: some View {
        if session.protectionStatus.canShowActivity {
            ContentUnavailableView {
                Text("Can’t Load Rules")
            } description: {
                Text("Try again once Rift reconnects to the filter.")
            } actions: {
                Button("Try Again") { Task { await model.reload() } }
            }
        } else {
            ContentUnavailableView {
                Text("Finish Setup First")
            } description: {
                Text("You can add rules once the network filter is on.")
            } actions: {
                Button("Show Status") { session.destination = .health }
            }
        }
    }
}

/// A blocklist, which is one row but many rules. The rule inspector could
/// only show the first of them.
private struct RuleBlocklistInspector: View {
    let row: RuleListRow
    let servers: Int
    let blocklists: [BlocklistSource]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RiftDesign.Spacing.s) {
                Label(name, systemImage: "doc.text")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("Turn this blocklist on or off in the sidebar.")
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, RiftDesign.Spacing.s)
                LabeledContent("Status", value: row.value.effectiveState.label)
                LabeledContent("Action", value: row.value.actionLabel)
                LabeledContent("Servers", value: servers.formatted())
                LabeledContent("App", value: row.appName)
                LabeledContent("Account", value: String(localized: "Every account"))
                if let source {
                    LabeledContent("Updated", value: source.importedAt.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("Times Used", value: row.timesUsed ?? String(localized: "Unknown"))
                if let last = row.value.usage.lastUsedAt {
                    LabeledContent("Last Used", value: last.formatted(date: .abbreviated, time: .shortened))
                }
            }
            .labeledContentStyle(RiftInspectorRowStyle())
            .padding(RiftDesign.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var source: BlocklistSource? {
        guard case .blocklist(let id) = row.rule.source else { return nil }
        return blocklists.first { $0.id == id }
    }

    private var name: String {
        source.map { DisplaySanitizer.plainText($0.name) } ?? String(localized: "Removed blocklist")
    }
}

/// One line above the table, when there's something to do about the rules it
/// lists. Only the first that applies is shown.
private struct RulesMessageBar: View {
    @Bindable var model: RulesWorkspaceController

    var body: some View {
        if model.loadFailed {
            RiftMessageBar(message: String(localized: "Couldn’t load the latest rules."), kind: .problem) {
                Button("Try Again") { Task { await model.reload() } }
            }
            Divider()
        } else if let item = model.subscription, RuleGroupSubscriptionBar.isNeeded(for: item) {
            RuleGroupSubscriptionBar(item: item, model: model)
                .task(id: model.generation) { await RuleGroupSubscriptions.shared.notePendingChanges() }
            Divider()
        } else if let application = model.query.application {
            RiftMessageBar(message: String(localized: "Rules that can apply to \(model.name(of: application))")) {
                Button("Show All") { model.query.application = nil }
            }
            Divider()
        } else if let summary, !deletable.isEmpty {
            RiftMessageBar(message: summary) {
                Button("Delete All…") { model.delete(deletable) }
            }
            Divider()
        }
    }

    private var deletable: Set<UUID> { Set(model.rows.filter(\.isEditable).map(\.id)) }

    private var summary: String? {
        let count = deletable.count
        return switch model.query.filter {
        case .redundant: String(localized: "\(count) rules change nothing, because other rules already decide everything they match.")
        case .unused: String(localized: "\(count) rules haven’t matched a connection since history began.")
        case .expired: String(localized: "\(count) rules expired and no longer apply.")
        default: nil
        }
    }
}

/// Puts the last rule change in the Edit menu's own Undo and Redo, so Command-Z
/// works on this page. A text field being edited keeps them for its text.
private struct RuleUndoSupport: ViewModifier {
    let isEditingText: Bool
    @Environment(AppSession.self) private var session
    @Environment(\.undoManager) private var undoManager
    @State private var target = Target()

    private final class Target {}

    /// What the menu should offer. Nil when there's nothing to undo here.
    private struct Offer: Equatable {
        let name: String
        let isRedo: Bool
        let generation: UInt64?
    }

    private var offer: Offer? {
        let controller = session.controlPlane
        guard !isEditingText, controller.canUndoRuleChange else { return nil }
        return Offer(
            name: controller.ruleChanges.name, isRedo: controller.ruleChanges.isRedo,
            generation: controller.ruleChanges.plan?.expectedGeneration
        )
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: offer, initial: true) { _, offer in update(offer) }
            .onDisappear { undoManager?.removeAllActions(withTarget: target) }
    }

    private func update(_ offer: Offer?) {
        guard let undoManager, !undoManager.isUndoing, !undoManager.isRedoing else { return }
        undoManager.removeAllActions(withTarget: target)
        guard let offer else { return }
        let session = session
        let change: @MainActor (Target) -> Void = { _ in session.undoRuleChange() }
        if offer.isRedo {
            // An undo manager takes a redo only while it's undoing something.
            undoManager.registerUndo(withTarget: target) { [weak undoManager] target in
                undoManager?.registerUndo(withTarget: target, handler: change)
                undoManager?.setActionName(offer.name)
            }
            undoManager.undo()
        } else {
            undoManager.registerUndo(withTarget: target, handler: change)
            undoManager.setActionName(offer.name)
        }
    }
}

#if DEBUG
extension RulesWorkspaceController {
    /// Sets the page up the way the launch options ask.
    func applyPreviewOptions() {
        typealias Options = FixturePreviewOptions
        switch Options.ruleCollection {
        case "profile": sidebarSelection = profiles.first.map { .profile($0.id) } ?? .all
        case "group": sidebarSelection = groups.first.map { .group($0.id) } ?? .all
        case "blocklist": sidebarSelection = blocklists.first.map { .blocklist($0.id) } ?? .all
        default: break
        }
        if let filter = Options.ruleFilter { query.filter = filter }
        if let search = Options.ruleSearch { self.search = search }
        if Options.sortsRulesByPrecedence { query.sortsByPrecedence = true }
        if let app = Options.ruleApp { rows.first { $0.appName.contains(app) }?.application.map(showRules) }
        selection = Set(rows.prefix(Options.selectedRuleCount).map(\.id))
        if Options.deletesRules { delete(selection) }
        if Options.hidesInspector { showsInspector = false }
        if Options.opensRuleEditor { isAdding = true }
    }
}
#endif
