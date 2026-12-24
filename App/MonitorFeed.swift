import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// The single activity engine behind the Map page. The floating list, the
/// expanded table, the map, the timeline and the inspector all read from it,
/// so there is one query, one refresh pipeline and one selection.
@MainActor
@Observable
final class MonitorFeed {
    // MARK: Query
    var query: MonitorQueryState {
        didSet {
            guard query != oldValue else { return }
            if query.lens != oldValue.lens {
                ConnectionsGrouping.save(query.lens, for: session)
                // App and Count each belong to one of the two tables.
                if sort.column == .app || sort.column == .count { sort = .mostRecent }
            }
            scheduleQueryUpdate()
        }
    }
    var sort: MonitorHierarchySort {
        didSet { if sort != oldValue { requestPresentationRefresh() } }
    }
    /// Decision buckets cost a pass over every row; build them only while the
    /// timeline shows decisions.
    var wantsDecisionBuckets = false {
        didSet { if wantsDecisionBuckets, !oldValue { scheduleQueryUpdate() } }
    }
    /// The summary also costs a pass over every row; build it only while it shows.
    var wantsSummary = false {
        didSet { if wantsSummary, !oldValue { scheduleQueryUpdate() } }
    }

    /// First Seen reads saved history, so it loads only while the column shows.
    var wantsFirstSeen = false {
        didSet { if wantsFirstSeen, !oldValue { requestPresentationRefresh() } }
    }

    // MARK: Presentation
    private(set) var now: Date
    private(set) var hierarchy: [MonitorHierarchyNode] = []
    private(set) var displayedCount = 0
    private(set) var displayed: [MonitorDisplayRow] = []
    /// What the map draws. It ignores the country filter, so other countries
    /// stay clickable while one is chosen.
    private(set) var mapRows: [MonitorDisplayRow] = []
    private(set) var rowLookup: [String: MonitorEventRow] = [:]
    private(set) var traffic = LiveTrafficSnapshot.empty
    private(set) var decisions = DecisionBucketSnapshot(buckets: [], coverage: .gap)
    private(set) var summary = MonitorSummary.empty
    private(set) var loading = false
    private(set) var hasMore = false
    private(set) var windowIsVisible = false
    var loadError: String?

    // MARK: Selection and actions
    var selection: Set<String> {
        didSet { if selection != oldValue { selectionDidChange() } }
    }
    /// The selected rows, from the top of the list down.
    var selectedNodes: [MonitorHierarchyNode] = []
    /// Whether Allow and Block can do anything with the selection.
    var canDecideSelection = false
    var applyingEventID: String?
    var pendingManagedListOverride: MonitorHierarchyNode? { didSet { dialogsChanged() } }
    var pendingRuleRequest: MonitorRuleRequest? { didSet { dialogsChanged() } }
    var pendingBulkDecision: MonitorBulkDecision? { didSet { dialogsChanged() } }
    var pendingOverrideChoice: (request: MonitorRuleRequest, breadth: MonitorRuleBreadth, duration: MonitorRuleDuration)?

    /// One row at a time, for callers that don't deal with several. With
    /// several selected this is any one of them.
    var selectionID: String? {
        get { selection.first }
        set { selection = newValue.map { [$0] } ?? [] }
    }

    /// The selected row when there's exactly one.
    var selectedNode: MonitorHierarchyNode? { selectedNodes.count == 1 ? selectedNodes[0] : nil }

    var isMinimal: Bool { session.controlPlane.isMinimalActivity }

    /// Whether the loaded rows include `id`, even if filters hide it.
    /// Whether a missing requested connection is really gone, rather than
    /// outside what Rift has loaded.
    var rowsAreCompleteForRequest: Bool {
        rowsAreComplete && historyCoverage.coverage(for: .all, now: now) == .complete
    }

    @ObservationIgnored let session: AppSession
    /// The search, filters and time range from before a requested connection
    /// widened them.
    @ObservationIgnored var queryBeforeRequest: MonitorQueryState?
    @ObservationIgnored private let refreshCoordinator = VisualRefreshCoordinator()
    @ObservationIgnored private var queryTask: Task<Void, Never>?
    @ObservationIgnored private var activeQueryRequestID = MonitorQueryRequestID()
    @ObservationIgnored private var source: SourceCache?
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var visibleLimit = 1_000
    @ObservationIgnored private var pinnedEventID: String?
    @ObservationIgnored var selectedEventID: String?
    @ObservationIgnored private var rowsAreComplete = true
    @ObservationIgnored private var historyCoverage = HistoryCoverageSnapshot.unavailable
    /// App names already on screen. Built from the list rather than every row,
    /// because rows can number 50,000 and this runs about once a second.
    @ObservationIgnored private var knownNames: [ProcessIdentity: String] = [:]
    @ObservationIgnored private var firstSeen = MonitorFirstSeen()
    /// The day `firstSeen` was loaded. A new day loads it again.
    @ObservationIgnored private var firstSeenDay: Date?
    @ObservationIgnored private var firstSeenLoads = LoadOrder()
    /// Keeps rows in place while someone uses the list, so a click can't land
    /// on the wrong one.
    @ObservationIgnored private var hold = MonitorListHold()
    @ObservationIgnored private var orderIsBehind = false
    @ObservationIgnored private var release: Task<Void, Never>?
    @ObservationIgnored private var pointer: CGPoint?
    /// What the list on screen was built from. A new sort or filter applies
    /// at once, even while the list holds still.
    @ObservationIgnored private var publishedOrder: (query: MonitorQueryState, sort: MonitorHierarchySort)?

    private struct SourceCache {
        let snapshot: MonitorRowsSnapshot
        let revision: UInt64
        /// What the rows were loaded for.
        let query: MonitorQueryState
    }

    init(session: AppSession) {
        self.session = session
        query = session.savedMapState?.query
            ?? MonitorQueryState(lens: ConnectionsGrouping.saved, time: .tenMinutes)
        sort = session.savedMapState?.sort ?? .mostRecent
        selection = session.savedMapState?.selection ?? []
        selectedEventID = session.savedMapState?.selectedEventID
#if DEBUG
        now = session.isUIFixture ? MonitorFixtureData.referenceNow : Date()
#else
        now = Date()
#endif
    }

    // MARK: Lifecycle

    func start() {
        guard !ready else { return }
        if isMinimal { query.selectTimeFilter(.tenMinutes) }
        ready = true
        scheduleReload(immediate: true)
    }

    func stop() {
        session.savedMapState = SavedMapState(
            query: query, sort: sort, selection: selection,
            selectedEventID: selectedEventID
        )
        refreshCoordinator.stop()
        queryTask?.cancel()
        release?.cancel()
        release = nil
        if windowIsVisible { session.monitorDidDisappear() }
        if isMinimal { releaseActivity() }
        windowIsVisible = false
        ready = false
    }

    func visibilityChanged(_ visible: Bool) {
        guard visible != windowIsVisible else { return }
        windowIsVisible = visible
        if !visible { leftWindow() }
        if visible { session.controlPlane.monitorDidAppear() } else { session.monitorDidDisappear() }
        if !visible, isMinimal { releaseActivity() }
        refreshCoordinator.setVisible(visible)
        if visible { scheduleReload(immediate: true) }
    }

    func historyPreferenceChanged() {
        source = nil
        // A load that's still running can't bring back what's cleared here.
        firstSeenLoads.dropAll()
        firstSeen = MonitorFirstSeen()
        firstSeenDay = nil
        if isMinimal { query.selectTimeFilter(.tenMinutes); releaseActivity() }
        scheduleReload(immediate: true)
    }

    func scheduleReload(immediate: Bool = false) {
        guard ready else { return }
        if immediate { session.controlPlane.scheduleActivityDrain(immediate: true) }
        refreshCoordinator.request(immediate: immediate) { [weak self] in
            await self?.refresh(loadSource: true)
        }
    }

    func loadMore() {
        visibleLimit = min(displayedCount, visibleLimit + 1_000)
        requestPresentationRefresh()
    }

    func requestPresentationRefresh() {
        refreshCoordinator.request(immediate: true) { [weak self] in
            await self?.refresh(loadSource: false)
        }
    }

    private func scheduleQueryUpdate() {
        queryTask?.cancel()
        activeQueryRequestID = MonitorQueryRequestID()
        queryTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.requestPresentationRefresh()
        }
    }

    private func releaseActivity() {
        queryTask?.cancel()
        activeQueryRequestID = MonitorQueryRequestID()
        hierarchy = []; displayed = []; displayedCount = 0; rowLookup = [:]
        traffic = .empty
        decisions = DecisionBucketSnapshot(buckets: [], coverage: .gap)
        source = nil; pinnedEventID = nil
        publishedOrder = nil
        selection = []; selectedEventID = nil
    }

    // MARK: Holding the list still

    func hold(_ reason: WritableKeyPath<MonitorListHold, Bool>, _ value: Bool) {
        guard hold[keyPath: reason] != value else { return }
        hold[keyPath: reason] = value
        catchUpIfReleased()
    }

    /// Where the pointer is over the list, or nil once it leaves. Only
    /// movement counts, so a pointer left there doesn't freeze the list.
    func pointerMoved(to point: CGPoint?) {
        guard point != pointer else { return }
        pointer = point
        if point == nil {
            hold.pointerLeft()
            catchUpIfReleased()
        } else {
            hold.movedPointer(at: Date())
            releaseWhenIdle()
        }
    }

    /// The window lost focus or was hidden, so nobody is about to click.
    func leftWindow() {
        hold.leftWindow()
        catchUpIfReleased()
    }

    /// Selects rows the way a click or an arrow key does.
    func select(_ ids: Set<String>) {
        selection = ids
        hold.usedKeyboard(at: Date())
        releaseWhenIdle()
    }

    private func dialogsChanged() {
        hold(\.dialogIsOpen, pendingRuleRequest != nil || pendingBulkDecision != nil || pendingManagedListOverride != nil)
    }

    /// Waits until the pointer and keyboard have been still for long enough.
    /// One task does it, however often the pointer moves.
    private func releaseWhenIdle() {
        guard release == nil else { return }
        release = Task { [weak self] in
            while let date = self?.hold.release(after: Date()) {
                do { try await Task.sleep(for: .seconds(date.timeIntervalSinceNow)) } catch { return }
            }
            self?.release = nil
            self?.catchUpIfReleased()
        }
    }

    private func catchUpIfReleased() {
        guard orderIsBehind, !hold.isActive(at: Date()) else { return }
        orderIsBehind = false
        requestPresentationRefresh()
    }

    // MARK: Refresh

    private func refresh(loadSource: Bool) async {
        guard ready, windowIsVisible else { return }
        let interval = ActivityPerformance.signposter.beginInterval("Monitor Refresh")
        defer { ActivityPerformance.signposter.endInterval("Monitor Refresh", interval) }
        let requestID = activeQueryRequestID
        let state = query
        let sort = sort
        let includeDecisions = wantsDecisionBuckets
        let includeSummary = wantsSummary
        let revision = session.controlPlane.activityRevision
        let sameRange = source.map { state.canReuseRows(loadedFor: $0.query) } ?? false
        loading = source == nil
        defer { loading = false }
        do {
#if DEBUG
            let refreshedNow = session.isUIFixture ? now : Date()
#else
            let refreshedNow = Date()
#endif
            let snapshot: MonitorRowsSnapshot
            if !loadSource, let source, source.revision == revision, sameRange {
                snapshot = source.snapshot
            } else {
                let window = state.baseTimeWindow(now: refreshedNow).flatMap {
                    MonitorTimeWindow(start: $0.start, end: state.isLiveTimeRange ? nil : $0.end)
                }
                snapshot = try await session.controlPlane.monitorRowsSnapshot(
                    window: window, previous: sameRange ? source?.snapshot : nil
                )
            }
            if wantsFirstSeen || state.newToday { await loadFirstSeen(now: refreshedNow) }
            let context = searchContext()
            let evaluation = try await MonitorQueryEvaluator.evaluate(
                rows: snapshot.rows, state: state, now: refreshedNow,
                queryComplete: snapshot.isComplete, coverage: snapshot.coverage, context: context
            )
            var unfiltered = evaluation
            if state.country != nil {
                var mapState = state
                mapState.country = nil
                unfiltered = try await MonitorQueryEvaluator.evaluate(
                    rows: snapshot.rows, state: mapState, now: refreshedNow,
                    queryComplete: snapshot.isComplete, coverage: snapshot.coverage, context: context
                )
            }
            let pinnedID = session.requestedMonitorEventID ?? pinnedEventID
            let limit = visibleLimit
            let visibleSources = Array(evaluation.displayed.prefix(limit)).map(\.source)
            let coverages = try await session.controlPlane.monitorRuleCoverage(for: visibleSources)
            let presentation = try await ActivityPresentation.build(
                evaluation: evaluation, rows: snapshot.rows, query: state, now: refreshedNow,
                coverage: snapshot.coverage, isComplete: snapshot.isComplete,
                coverages: coverages, visibleLimit: limit, pinnedID: pinnedID,
                sort: sort, includeDecisions: includeDecisions, includeSummary: includeSummary,
                context: context
            )
            guard windowIsVisible, MonitorQueryPublication.permits(
                requestID, active: activeQueryRequestID, taskIsCancelled: Task.isCancelled
            ) else { return }
            source = SourceCache(snapshot: snapshot, revision: revision, query: state)
            publish(presentation, evaluation: evaluation, order: (state, sort), now: refreshedNow)
            let visibleMapRows = state.country == nil
                ? presentation.visibleRows : Array(unfiltered.displayed.prefix(limit))
            if mapRows != visibleMapRows { mapRows = visibleMapRows }
            rowsAreComplete = snapshot.isComplete
            historyCoverage = snapshot.coverage
            pinnedEventID = pinnedID.flatMap { id in evaluation.displayed.contains { $0.id == id } ? id : nil }
            restoreSelection()
            resolveRequestedSelection()
            loadError = nil
            signalFixtureReadiness()
        } catch is CancellationError {
        } catch {
            guard windowIsVisible, !Task.isCancelled, requestID == activeQueryRequestID else { return }
            loadError = String(localized: "Rift couldn’t refresh the connections. The list shows the last ones it loaded.")
        }
    }

    private func loadFirstSeen(now: Date) async {
        let day = Calendar.autoupdatingCurrent.startOfDay(for: now)
        guard firstSeenDay != day else { return }
        let load = firstSeenLoads.start()
        // Without history to read, the next refresh tries again.
        guard let loaded = await session.controlPlane.monitorFirstSeen(), firstSeenLoads.finish(load) else { return }
        firstSeen = loaded
        firstSeenDay = day
    }

    private func searchContext() -> MonitorSearchContext {
        var pending = hierarchy
        while let node = pending.popLast() {
            if let identity = node.presentationIdentity,
               knownNames[identity] == nil,
               let name = session.applicationArtwork.cachedArtworkIfAvailable(for: identity)?.displayName {
                knownNames[identity] = name
            }
            pending.append(contentsOf: node.children ?? [])
        }
        let table = NetworkMapStore.shared.resources?.table
        let lookup: @Sendable (IPAddress) -> String?
#if DEBUG
        if session.isUIFixture {
            lookup = { MonitorFixtureData.countryCode(for: $0) }
        } else {
            lookup = { table?.countryCode(for: $0) }
        }
#else
        lookup = { table?.countryCode(for: $0) }
#endif
        return MonitorSearchContext(
            displayNames: knownNames,
            countryCode: lookup,
            countryName: { Locale.autoupdatingCurrent.localizedString(forRegionCode: $0) },
            firstSeen: firstSeen
        )
    }

    /// Assigns only what changed, so views that read unchanged values don't
    /// re-evaluate.
    private func publish(
        _ presentation: ActivityPresentation,
        evaluation: MonitorQueryEvaluation,
        order: (query: MonitorQueryState, sort: MonitorHierarchySort),
        now refreshedNow: Date
    ) {
        if now != refreshedNow { now = refreshedNow }
        if displayedCount != evaluation.displayed.count { displayedCount = evaluation.displayed.count }
        let more = evaluation.displayed.count > visibleLimit
        if hasMore != more { hasMore = more }
        if displayed != presentation.visibleRows { displayed = presentation.visibleRows }
        let holds = hold.isActive(at: Date()) && publishedOrder.map { $0 == order } == true
        publishedOrder = order
        var nextHierarchy = presentation.hierarchy
        var nextLookup = presentation.rowLookup
        if holds {
            nextHierarchy = MonitorHierarchyOrder.keepingPositions(of: hierarchy, in: nextHierarchy, retainsMissing: true)
            orderIsBehind = nextHierarchy.map(\.id) != presentation.hierarchy.map(\.id)
            for id in MonitorHierarchyOrder.retainedEventIDs(in: nextHierarchy, missingFrom: Set(nextLookup.keys)) {
                nextLookup[id] = rowLookup[id]
            }
        }
        if rowLookup != nextLookup { rowLookup = nextLookup }
        if hierarchy != nextHierarchy {
            // Rows move without animation.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { hierarchy = nextHierarchy }
        }
        if traffic != presentation.traffic { traffic = presentation.traffic }
        if presentation.includesDecisions, decisions != presentation.decisions {
            decisions = presentation.decisions
        }
        if let next = presentation.summary, summary != next { summary = next }
    }

    private func signalFixtureReadiness() {
#if DEBUG
        guard session.isUIFixture else { return }
        MonitorFixtureData.signalVisualReadiness()
#endif
    }
}
