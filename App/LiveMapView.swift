import RiftControl
import RiftCore
import SwiftUI

/// The Map page: the map above a docked timeline and table of connections,
/// with details in the inspector. It replaces the old Map and Activity pages.
struct LiveMapView: View {
    @Bindable var session: AppSession
    @AppStorage("liveMapTrafficChartVisible") private var showingTimeline = true
    @AppStorage("liveMapStyle") private var mapStyle = NetworkMapStyle.standard
    @AppStorage("liveMapTimelineMode") private var timelineMode = RiftTimelineMode.traffic
    /// Keeps the inspector open with a summary when nothing is selected.
    @AppStorage("liveMapSummaryShown") private var summaryShown = false
    @State private var feed: MonitorFeed
    @State private var originController: MapOriginController
    @State private var mapHidden = false
    @State private var showingMapInformation = false
    @State private var mapFitRequest = 0
    @State private var mapPosition = NetworkMapPosition()
    /// What SwiftUI shows. It ignores a change while the inspector still opens or
    /// closes, and then reports the older one.
    @State private var inspectorOpen = false
    @State private var inspectorChanged = Date.distantPast
    @FocusState private var searchFocused: Bool

    init(session: AppSession) {
        self.session = session
        _feed = State(initialValue: MonitorFeed(session: session))
        _originController = State(initialValue: MapOriginController(persists: !session.isUIFixture))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = feed.loadError {
                RiftMessageBar(message: error, kind: .problem) { EmptyView() }
                Divider()
            }
            RiftVerticalSplit(topHidden: mapHidden, minTop: 180, minBottom: 260) {
                map
            } bottom: {
                connections
            }
        }
        .riftPage()
        .inspector(isPresented: $inspectorOpen) {
            inspector.inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
        .onChange(of: inspectorShown, initial: true) { _, shown in
            inspectorChanged = Date()
            inspectorOpen = shown
        }
        .onChange(of: inspectorOpen) { _, open in
            guard open != inspectorShown else { return }
            if Date().timeIntervalSince(inspectorChanged) < 1 {
                Task { inspectorOpen = inspectorShown }
            } else if !open {
                hideInspector()
            }
        }
        .navigationTitle("Map")
        .focusedSceneValue(\.mapCommands, mapCommands)
        .sheet(item: $feed.pendingRuleRequest) { request in
            RuleScopeChooser(request: request) { breadth, duration in
                feed.pendingRuleRequest = nil
                feed.applyRule(request, breadth: breadth, duration: duration)
            } cancel: {
                feed.pendingRuleRequest = nil
            }
        }
        .onChange(of: session.controlPlane.ruleChanges.revision) { _, _ in
            feed.requestPresentationRefresh()
        }
#if DEBUG
        .task {
            if let country = FixturePreviewOptions.sampleCountry { feed.query.country = country }
            if ProcessInfo.processInfo.arguments.contains("--ui-fixture-past") {
                feed.query.navigateTime(.previous, now: feed.now)
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-fixture-range"),
               let grid = feed.query.timelineGrid(now: feed.now) {
                let start = TimelineSelection(slot: grid.count / 3)
                feed.query.select(start.extended(to: grid.count * 2 / 3), in: grid, now: feed.now)
            }
            if FixturePreviewOptions.selectsConnection {
                for _ in 0..<50 where feed.hierarchy.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                feed.selectionID = feed.hierarchy.dropFirst().first?.id
            }
            guard let step = FixturePreviewOptions.sampleRuleAction else { return }
            try? await Task.sleep(for: .seconds(2))
            guard let node = feed.hierarchy.first(where: {
                $0.ruleSeedEventID != nil && $0.aggregate.denied == 0
            }) else { return }
            feed.selectionID = node.id
            feed.requestRule(.deny, for: node)
            guard step != "chooser" else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if let request = feed.pendingRuleRequest {
                feed.pendingRuleRequest = nil
                feed.applyRule(request, breadth: request.options[0], duration: .always)
            }
            guard step == "undo" else { return }
            try? await Task.sleep(for: .seconds(2))
            _ = try? await session.controlPlane.undoLastRuleChange()
            session.controlPlane.actionResults.post(String(localized: "Undone."), offersUndo: true)
        }
#endif
        .searchable(text: $feed.query.search, placement: .toolbar, prompt: "Search")
        .searchFocused($searchFocused)
        .toolbar { toolbar }
        .task { start() }
        .modifier(ActivityRefreshSignal(controller: session.controlPlane, changed: { feed.scheduleReload() }))
        .onChange(of: session.controlPlane.persistentHistoryEnabled) { _, _ in feed.historyPreferenceChanged() }
        .background(ActivityWindowVisibility(changed: visibilityChanged))
        .onChange(of: session.requestedMapSearch, initial: true) { _, search in
            guard let search else { return }
            feed.query.search = search
            session.requestedMapSearch = nil
        }
        .onChange(of: session.requestedMonitorEventID, initial: true) { _, id in
            guard id != nil else { return }
            feed.acceptRequestedSelection()
        }
        .onChange(of: session.showsConnectionTable, initial: true) { _, show in
            guard show else { return }
            mapHidden = true
            session.showsConnectionTable = false
        }
        .onChange(of: timelineMode, initial: true) { _, mode in feed.wantsDecisionBuckets = mode == .decisions }
        .onChange(of: summaryShown, initial: true) { _, shown in feed.wantsSummary = shown }
        .onExitCommand(perform: escape)
        .onDisappear {
            feed.stop()
            originController.cancelPlacement()
        }
        .modifier(MonitorManagedListOverrideConfirmation(
            pending: $feed.pendingManagedListOverride,
            confirm: feed.confirmManagedListOverride
        ))
    }

    // MARK: Panes

    private var map: some View {
        LiveMapCanvas(
            displayed: feed.mapRows,
            selectedCountry: feed.query.country,
            selectCountry: { feed.query.country = $0 },
            originController: originController,
            selectedEventIDs: Set(feed.selectedNode?.eventIDs ?? []),
            selectedRowID: feed.selectionID,
            position: mapPosition,
            windowIsVisible: feed.windowIsVisible,
            isPreview: session.isUIFixture,
            promptsForLocation: session.protectionStatus.canShowActivity,
            style: mapStyle,
            fitRequest: mapFitRequest,
            onReady: signalFixtureReadiness
        )
    }

    private var connections: some View {
        VStack(spacing: 0) {
            if showingTimeline {
                RiftTimeline(
                    mode: $timelineMode,
                    query: $feed.query,
                    traffic: feed.traffic,
                    decisions: feed.decisions,
                    now: feed.now,
                    isMinimal: feed.isMinimal,
                    isPlacingLocation: originController.isPlacingManually
                )
                Divider()
            } else if feed.query.isViewingPast {
                timeBar
                Divider()
            }
            ConnectionsPanel(
                feed: feed,
                artworkStore: session.applicationArtwork,
                mapHidden: mapHidden,
                toggleMap: { mapHidden.toggle() }
            )
        }
    }

    /// The time on screen when the timeline, which says it, is hidden.
    private var timeBar: some View {
        let selected = feed.query.selectedTimeRange.flatMap { range in
            feed.traffic.grid.flatMap { grid in
                TimelineSelection(range, in: grid).map { grid.title(of: $0.slots) }
            }
        }
        return RiftMessageBar(
            message: [feed.query.pastRangeTitle(now: feed.now), selected].compactMap { $0 }.joined(separator: ", ")
        ) {
            if feed.query.selectedTimeRange != nil {
                Button("Clear") { feed.query.selectTimeRange(nil, now: feed.now) }
            }
            if feed.query.isPastRange {
                Button("Show Live") { feed.query.showNow() }
            }
        }
    }

    /// The inspector shows the selected connection, or a summary when
    /// nothing is selected and the summary is on.
    private var inspectorShown: Bool { feed.selectedNode != nil || summaryShown }

    private func hideInspector() {
        feed.selectionID = nil
        summaryShown = false
    }

    private func toggleInspector() {
        if inspectorShown { hideInspector() } else { summaryShown = true }
    }

    @ViewBuilder
    private var inspector: some View {
        if let node = feed.selectedNode {
            ConnectionInspectorView(
                node: node,
                row: feed.selectedRow,
                applyingEventID: feed.applyingEventID,
                artworkStore: session.applicationArtwork,
                apply: { feed.requestRule($0, for: node) },
                showRules: { feed.showRules(for: node) },
                ruleSummaries: { await session.controlPlane.ruleSummaries($0) },
                canDecide: feed.canDecide(node)
            )
        } else {
            MonitorSummaryView(
                summary: feed.summary,
                isViewingPast: feed.query.isViewingPast
            )
        }
    }

    private var mapCommands: MapCommandActions {
        let selected = feed.selectedNode
        return MapCommandActions(
            mapHidden: mapHidden,
            inspectorShown: inspectorShown,
            timelineShown: showingTimeline,
            toggleMap: { mapHidden.toggle() },
            toggleInspector: toggleInspector,
            toggleTimeline: { showingTimeline.toggle() },
            find: { searchFocused = true },
            startFromNow: { feed.query.startFromNow(Date()) },
            decide: selected.flatMap { node in
                feed.canDecide(node) ? { feed.requestRule($0, for: node) } : nil
            },
            showRule: selected.flatMap { node in
                node.ruleCoverage.ruleIDs.isEmpty ? nil : { feed.showRules(for: node) }
            }
        )
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            RiftDecisionButtons(decide: feed.selectedNode.flatMap { node in
                feed.canDecide(node) ? { feed.requestRule($0, for: node) } : nil
            })
        }
        ToolbarItemGroup(placement: .primaryAction) {
            mapMenu
            Button { showingTimeline.toggle() } label: {
                Label(showingTimeline ? "Hide Timeline" : "Show Timeline", systemImage: "chart.bar")
            }
            .help(showingTimeline ? "Hide the timeline" : "Show the timeline")
            Button(action: toggleInspector) {
                Label(inspectorShown ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right")
            }
            .help(inspectorShown
                ? "Hide the inspector"
                : "Show the inspector, with a summary when no connection is selected")
        }
    }

    private var mapMenu: some View {
        Menu {
            Picker("Map Style", selection: $mapStyle) {
                ForEach(NetworkMapStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Button("Show All Routes") {
                feed.query.country = nil
                feed.selectionID = nil
                mapFitRequest &+= 1
            }
            .disabled(originController.origin == nil || mapHidden)
            Divider()
            Button("Set This Mac’s Location…") {
                mapHidden = false
                originController.beginManualPlacement()
            }
            Button("Remove Location", action: originController.clearOrigin)
                .disabled(originController.origin == nil)
            Divider()
            Button("About the Map…") { showingMapInformation = true }
        } label: {
            Label("Map", systemImage: "map")
        }
        .help("Map style, routes and location")
        .popover(isPresented: $showingMapInformation) { LiveMapInformation() }
    }

    // MARK: Lifecycle

    private func start() {
#if DEBUG
        if session.isUIFixture, MonitorFixtureData.scenario != .missingOrigin,
           let coordinate = try? CoarseMapCoordinate(latitude: 37.75, longitude: -122.5) {
            originController.origin = CoarseMapOrigin(coordinate: coordinate)
        }
#endif
        feed.start()
    }

    private func visibilityChanged(_ visible: Bool) {
        feed.visibilityChanged(visible)
        if !visible { originController.cancelPlacement() }
    }

    /// Undoes one thing at a time. The timeline cancels a drag itself.
    private func escape() {
        if originController.isPlacingManually {
            originController.cancelPlacement()
        } else if feed.query.selectedTimeRange != nil {
            feed.query.selectTimeRange(nil, now: feed.now)
        } else if feed.selectionID != nil {
            feed.selectionID = nil
        } else if feed.query.country != nil, !mapHidden {
            feed.query.country = nil
        } else if mapHidden {
            mapHidden = false
        }
    }

    private func signalFixtureReadiness() {
#if DEBUG
        guard session.isUIFixture else { return }
        MonitorFixtureData.signalVisualReadiness()
#endif
    }
}
