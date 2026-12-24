import RiftControl
import RiftCore
import Foundation
import Observation

/// The rules the app shows, and the commands that change them. The sidebar
/// uses it on every page, so it outlives the Rules page.
@MainActor
@Observable
final class RulesWorkspaceController {
    enum RequestedFocusResult: Equatable {
        case focused
        case notFound
        case loadFailed
    }

    let controlPlane: ControlPlaneController
    @ObservationIgnored let artworkStore: ApplicationArtworkStore

    // MARK: What's loaded

    private(set) var list = RuleList.empty
    private(set) var allRules: [Rule] = []
    private(set) var groups: [LocalRuleGroup] = []
    private(set) var profiles: [PolicyProfile] = []
    private(set) var blocklists: [BlocklistSource] = []
    private(set) var activeProfileID: UUID?
    private(set) var generation: UInt64 = 0
    private(set) var previewEnvironment: RulePreviewEnvironment?
    private(set) var identityChoices = [RuleIdentityChoice(process: .anyProcess, permitsSystemOwner: false)]
    private(set) var hasLoaded = false
    /// The last load failed. Rules from an earlier load stay in the list.
    private(set) var loadFailed = false

    // MARK: What's listed

    /// The sidebar selection, filter, search and order.
    var query = RuleListQuery() {
        didSet {
            guard query != oldValue else { return }
            refresh()
            revealSelection()
        }
    }
    private(set) var listed = RuleListQuery.Result.empty
    var rows: [RuleListRow] { listed.rows }
    var selection: Set<UUID> = [] { didSet { if selection != oldValue { findSelection() } } }
    private(set) var selectedRows: [RuleListRow] = []
    /// Where the selected rows are in the list.
    private(set) var selectedPlaces: Set<Int> = []
    /// Goes up each time the rows are worked out.
    private(set) var refreshCount = 0
    /// Goes up when the table should scroll to the selected rule.
    private(set) var revealCount = 0
    /// Moves on while the page shows times, so they stay right.
    private(set) var now = Date()
    /// Finding redundant rules compares every rule with the others, so it
    /// runs only for that filter. Nil until then.
    private(set) var redundant: Set<UUID>?

    var sidebarSelection: RulesSidebarSelection = .all {
        didSet { query.collection = sidebarSelection.collectionFilter }
    }
    var search: String {
        get { query.search }
        set { query.search = newValue }
    }

    // MARK: What's open

    var isAdding = false
    var editing: RuleRowViewValue?
    var bulkEditing = false
    var isSubscribing = false
    var showsInspector = true
    var isConfirmingDelete = false
    /// What the person is asked to confirm. It stays the same if the rules
    /// load again meanwhile.
    private(set) var deletion = RuleDeletion(rows: [], skipped: 0)
    /// A file chosen in Import Rules, waiting for the person to confirm.
    var pendingImport: PendingRuleImport?
    @ObservationIgnored private(set) var bulkEditIDs: Set<UUID> = []
    /// What a checkbox shows while its change is being saved.
    private(set) var savingEnabled: [UUID: Bool] = [:]

    @ObservationIgnored private var workspace: RuleWorkspaceSnapshot?
    @ObservationIgnored private var appNames: [ProcessIdentity: String] = [:]
    @ObservationIgnored private var lookedUpNames: Set<ProcessIdentity> = []
    @ObservationIgnored private var nameTask: Task<Void, Never>?
    @ObservationIgnored private var redundantTask: Task<Void, Never>?
    @ObservationIgnored private var lastCommand: Task<Bool, Never>?
    @ObservationIgnored private var startedLoads = 0
    @ObservationIgnored private var finishedLoad = 0

    init(controlPlane: ControlPlaneController, artworkStore: ApplicationArtworkStore) {
        self.controlPlane = controlPlane
        self.artworkStore = artworkStore
    }

    var title: String {
        let name: String? = switch sidebarSelection {
        case .all: nil
        case .profile(let id): profiles.first { $0.id == id }?.name
        case .group(let id): groups.first { $0.id == id }?.name
        case .blocklist(let id): blocklists.first { $0.id == id }?.name
        }
        return name.map { DisplaySanitizer.plainText($0) } ?? String(localized: "Rules")
    }

    // MARK: Loading

    /// Loads the rules when the Rules page appears, and looks again for the
    /// names of apps that weren't found before.
    @discardableResult
    func pageAppeared() async -> Bool {
        lookedUpNames.formIntersection(appNames.keys)
        return await reload()
    }

    @discardableResult
    func reload() async -> Bool {
        startedLoads += 1
        let load = startedLoads
#if DEBUG
        let start = ContinuousClock.now
#endif
        do {
            guard let snapshot = try await controlPlane.ruleWorkspaceSnapshot() else {
                throw ControlPlaneController.RuleCommandError.missingConfiguration
            }
            let built = await Self.list(snapshot, names: appNames)
            // Loads can overlap. One that started later has newer rules.
            guard load > finishedLoad else { return true }
            finishedLoad = load
            show(built, from: snapshot)
#if DEBUG
            RuleTableTiming.log("loaded \(list.rows.count) rows", since: start)
#endif
        } catch {
            guard load > finishedLoad else { return !loadFailed }
            finishedLoad = load
            loadFailed = true
            return false
        }
        lookUpNames()
        if let choices = try? await controlPlane.ruleIdentityChoices() { identityChoices = choices }
        if let configuration = workspace?.configuration,
           let environment = try? await controlPlane.rulePreviewEnvironment(configuration: configuration) {
            previewEnvironment = environment
        }
        return true
    }

    private func show(_ built: RuleList, from snapshot: RuleWorkspaceSnapshot) {
        let configuration = snapshot.configuration
        workspace = snapshot
        list = built
        // The search for redundant rules starts again with the new ones.
        redundantTask?.cancel()
        redundant = nil
        allRules = configuration.rules
        groups = configuration.localGroups
        profiles = configuration.profiles
        blocklists = configuration.blocklists
        activeProfileID = configuration.activeProfileID
        generation = snapshot.generation
        now = Date()
        loadFailed = false
        hasLoaded = true
        if !sidebarSelectionExists { sidebarSelection = .all }
        refresh()
    }

    /// Off the main thread, because a long list takes a moment to work out.
    private nonisolated static func list(
        _ snapshot: RuleWorkspaceSnapshot, names: [ProcessIdentity: String]
    ) async -> RuleList {
        await Task.detached(priority: .userInitiated) {
            RuleList(snapshot: snapshot, appNames: names)
        }.value
    }

    /// Finds the apps' own names, such as “Google Chrome”, and then sorts the
    /// list once instead of after each name.
    private func lookUpNames() {
        let missing = list.applications.subtracting(lookedUpNames)
        guard !missing.isEmpty else { return }
        nameTask?.cancel()
        nameTask = Task {
            var names = appNames
            for application in missing {
                names[application] = await artworkStore.artwork(for: application)?.displayName
                guard !Task.isCancelled else { return }
            }
            lookedUpNames.formUnion(missing)
            guard names != appNames else { return }
            appNames = names
            while let snapshot = workspace {
                let load = finishedLoad
                let built = await Self.list(snapshot, names: names)
                guard !Task.isCancelled else { return }
                // Rules that loaded meanwhile need the names too.
                guard load == finishedLoad else { continue }
                list = built
                refresh()
                return
            }
        }
    }

    /// Works out the listed rows again from what's loaded. This is all that
    /// sorting, filtering and searching do.
    private func refresh() {
        if query.filter == .redundant, redundant == nil { findRedundant() }
#if DEBUG
        let start = ContinuousClock.now
#endif
        listed = query.rows(in: list, redundant: redundant ?? [], now: now)
#if DEBUG
        RuleTableTiming.log("listed \(listed.rows.count) of \(list.rows.count) rows", since: start)
#endif
        if !selection.isEmpty { selection.formIntersection(listed.rows.map(\.id)) }
        findSelection()
        refreshCount += 1
    }

    private func findSelection() {
        let places = selection.isEmpty ? [] : rows.indices.filter { selection.contains(rows[$0].id) }
        selectedPlaces = Set(places)
        selectedRows = places.map { rows[$0] }
    }

    private func revealSelection() { if !selection.isEmpty { revealCount += 1 } }

    func row(at place: Int) -> RuleListRow? { rows.indices.contains(place) ? rows[place] : nil }

    func ids(at places: Set<Int>) -> Set<UUID> { Set(places.compactMap { row(at: $0)?.id }) }

    var isFindingRedundant: Bool { query.filter == .redundant && redundant == nil }

    private func findRedundant() {
        redundantTask?.cancel()
        let rules = allRules
        redundantTask = Task {
            let found = await Task.detached(priority: .userInitiated) {
                Set(RuleRedundancy.redundantRules(in: rules, now: Date()).keys)
            }.value
            guard !Task.isCancelled else { return }
            redundant = found
            refresh()
        }
    }

    var hasTemporaryRules: Bool { list.rows.contains { $0.rule.expiresAt != nil } }

    /// Whether the page shows how long ago or until something is.
    var showsTime: Bool { hasTemporaryRules || subscription != nil }

    /// Keeps “Ends in 42 minutes” right until the task that calls it is
    /// cancelled. Rows are only worked out again when a rule expires.
    func keepTime() async {
        while showsTime, !Task.isCancelled {
            let before = now
            now = Date()
            if list.rows.contains(where: { $0.rule.expiresAt.map { $0 > before && $0 <= now } ?? false }) { refresh() }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    private var sidebarSelectionExists: Bool {
        switch sidebarSelection {
        case .all: true
        case .profile(let id): profiles.contains { $0.id == id }
        case .group(let id): groups.contains { $0.id == id }
        case .blocklist(let id): blocklists.contains { $0.id == id }
        }
    }

    // MARK: Finding rules

    func focusRuleIDs(_ ids: Set<UUID>) -> RequestedFocusResult {
        selection = list.rows(showing: ids).intersection(rows.map(\.id))
        revealSelection()
        guard selection.isEmpty, !ids.isEmpty else { return .focused }
        report(String(localized: "That rule no longer exists or isn’t available to your account."))
        return .notFound
    }

    /// Selects rules on this page and scrolls to them, without the filters
    /// that hide any of them.
    func show(_ ids: Set<UUID>) {
        let wanted = list.rows(showing: ids)
        if !wanted.isSubset(of: rows.map(\.id)) { query.clearFilters() }
        selection = wanted.intersection(rows.map(\.id))
        revealSelection()
    }

    func focusRuleIDsAfterReload(_ ids: Set<UUID>) async -> RequestedFocusResult {
        sidebarSelection = .all
        query = RuleListQuery()
        guard await reload() else { return .loadFailed }
        return focusRuleIDs(ids)
    }

    func showRules(for application: ProcessIdentity) {
        sidebarSelection = .all
        var query = RuleListQuery()
        query.application = application
        self.query = query
    }

    func name(of application: ProcessIdentity) -> String {
        DisplaySanitizer.plainText(appNames[application] ?? MonitorQuery.identityLabel(application))
    }

    // MARK: Changing rules

    var isBusy: Bool { controlPlane.ruleChanges.isRunning }

    func rows(_ ids: Set<UUID>) -> [RuleListRow] {
        ids.isEmpty ? [] : rows.filter { ids.contains($0.id) }
    }

    /// The rows a command applies to when it's used on `row`: the selection
    /// when the row is part of it, as in other tables.
    func target(_ row: RuleListRow) -> Set<UUID> {
        selection.contains(row.id) ? selection : [row.id]
    }

    func editable(_ ids: Set<UUID>) -> Set<UUID> { Set(rows(ids).filter(\.isEditable).map(\.id)) }

    /// Opens the editor for one rule, or changes several together. A rule that
    /// can't be edited is shown in the inspector.
    func edit(_ ids: Set<UUID>) {
        let rows = rows(ids).filter(\.isEditable)
        if rows.count == 1 {
            editing = rows[0].value
        } else if rows.count > 1 {
            bulkEditIDs = Set(rows.map(\.id))
            bulkEditing = true
        } else if !ids.isEmpty {
            selection = ids
            showsInspector = true
        }
    }

    func delete(_ ids: Set<UUID>) {
        let rows = rows(ids), deletable = rows.filter(\.isEditable)
        guard !isBusy, !deletable.isEmpty else { return }
        deletion = RuleDeletion(rows: deletable, skipped: rows.count - deletable.count)
        isConfirmingDelete = true
    }

    func isEnabled(_ row: RuleListRow) -> Bool { savingEnabled[row.id] ?? row.rule.isEnabled }

    /// Turns the rules on if any of them is off, and off otherwise.
    func toggleEnabled(_ ids: Set<UUID>) {
        let rows = rows(ids).filter(\.isEditable)
        guard !rows.isEmpty else { return }
        setEnabled(!rows.allSatisfy(isEnabled), ids)
    }

    func setEnabled(_ enabled: Bool, _ ids: Set<UUID>) {
        let ids = editable(ids)
        guard !ids.isEmpty, !isBusy else { return }
        for id in ids { savingEnabled[id] = enabled }
        Task {
            await ruleCommand(enabled ? String(localized: "Turn On Rules") : String(localized: "Turn Off Rules")) {
                try await $0.setRulesEnabled(ids, enabled: enabled, expectedGeneration: $1)
            }
            for id in ids { savingEnabled[id] = nil }
        }
    }

    func markReviewed(_ reviewed: Bool, _ ids: Set<UUID>) async {
        await ruleCommand(reviewed ? String(localized: "Mark as Reviewed") : String(localized: "Mark as Needs Review")) {
            try await $0.markRulesReviewed(ids, reviewed: reviewed, expectedGeneration: $1)
        }
    }

    func makePermanent(_ ids: Set<UUID>) async {
        await ruleCommand(String(localized: "Make Rules Permanent")) {
            try await $0.makeRulesPermanent(ids, expectedGeneration: $1)
        }
    }

    var bulkEditRules: [Rule] { allRules.filter { bulkEditIDs.contains($0.id) } }

    func saveBulkEdit(_ edit: RuleBulkEdit) async -> Bool {
        let ids = bulkEditIDs
        return await ruleCommand(String(localized: "Edit Rules")) {
            try await $0.mutateRules(expectedGeneration: $1, kind: "editRules") { rules in
                try edit.applied(to: rules, ids: ids, now: Date())
            }
        }
    }

    func confirmDelete() {
        let ids = deletion.ids
        Task {
            await ruleCommand(String(localized: "Delete Rules")) {
                try await $0.deleteRules(ids, expectedGeneration: $1)
            }
        }
    }

    func duplicate(_ id: UUID) async {
        await ruleCommand(String(localized: "Duplicate Rule")) {
            try await $0.duplicateRule(id, expectedGeneration: $1)
        }
    }

    func move(_ ids: Set<UUID>, toGroup group: UUID?) async {
        await ruleCommand(String(localized: "Move Rules to Group")) {
            try await $0.assignRulesToGroup(ids, groupID: group, expectedGeneration: $1)
        }
    }

    func move(_ ids: Set<UUID>, toProfile profile: UUID?) async {
        await ruleCommand(String(localized: "Move Rules to Profile")) {
            try await $0.assignRulesToProfile(ids, profileID: profile, expectedGeneration: $1)
        }
    }

    func edit(_ id: UUID, draft: ManualRuleDraft) async -> Bool {
        await ruleCommand(String(localized: "Edit Rule")) {
            try await $0.editRule(id, draft: draft, expectedGeneration: $1)
        }
    }

    func create(_ draft: ManualRuleDraft) async -> Bool {
        await ruleCommand(String(localized: "Add Rule")) {
            try await $0.createManualRule(draft, expectedGeneration: $1)
        }
    }

    /// A change, given the controller and the generation of the rules it's made to.
    typealias Change = @MainActor (ControlPlaneController, UInt64) async throws -> ConfigurationMutationResult

    @discardableResult
    func ruleCommand(_ name: String, _ change: @escaping Change) async -> Bool {
        await definitionCommand(
            String(localized: "The change wasn’t saved. Your rules may have changed, so check them and try again.")
        ) { controller, generation in
            controller.ruleChanges.nextChangeName = name
            defer { controller.ruleChanges.nextChangeName = nil }
            return try await change(controller, generation)
        }
    }

    /// Makes a change, loads the rules again, and says something only when it
    /// didn't work or needs attention. Changes run one after the other,
    /// because each one needs the rules the one before it left.
    func definitionCommand(_ failureMessage: String, _ change: @escaping Change) async -> Bool {
#if DEBUG
        // The preview has no saved rules to change.
        if controlPlane.isUIFixture { return true }
#endif
        let previous = lastCommand
        let command = Task {
            _ = await previous?.value
            do {
                let result = try await change(controlPlane, generation)
                await reload()
                present(result)
                return true
            } catch {
                await reload()
                report(ConfigurationLock.message(for: error) ?? failureMessage)
                return false
            }
        }
        lastCommand = command
        return await command.value
    }

    func present(_ result: ConfigurationMutationResult) {
        if result.requiresAttention { controlPlane.actionResults.post(result.message, tone: .pending) }
    }

    /// Says what went wrong at the bottom of the page.
    func report(_ message: String) { controlPlane.actionResults.post(message, tone: .failure) }
}

#if DEBUG
import OSLog

/// How long the Rules table takes, for `--ui-fixture-rules many`. Read it with
/// `log show --predicate 'category == "rules-table"'`.
enum RuleTableTiming {
    private static let logger = Logger(subsystem: "io.rift.preview", category: "rules-table")

    static func log(_ what: String, since start: ContinuousClock.Instant) {
        guard FixturePreviewOptions.sampleRules == .many else { return }
        let time = (ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))
        logger.notice("\(what, privacy: .public): \(time, privacy: .public)")
    }
}
#endif
