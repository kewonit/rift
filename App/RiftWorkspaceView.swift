import AppKit
import SwiftUI

enum AppDestination: String, CaseIterable, Identifiable, Hashable {
    case liveMap
    case review
    case rules
    case health

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liveMap: String(localized: "Map")
        case .review: String(localized: "Review")
        case .rules: String(localized: "Rules")
        case .health: String(localized: "Status")
        }
    }

    var symbol: String {
        switch self {
        case .liveMap: "map"
        case .review: "tray"
        case .rules: "list.bullet"
        case .health: "shield"
        }
    }

    init?(deepLink url: URL) {
        guard url.scheme?.lowercased() == "rift" else { return nil }
        let value = url.host?.lowercased() ?? url.pathComponents.dropFirst().first?.lowercased()
        switch value {
        // Activity now lives in the Map page's connection table.
        case "map", "live-map", "activity": self = .liveMap
        case "review": self = .review
        case "rules": self = .rules
        case "health", "status": self = .health
        default: return nil
        }
    }
}

struct RiftRootView: View {
    @Bindable var session: AppSession

    var body: some View {
#if DEBUG
        if MonitorFixtureData.usesStatusMenuPreview {
            StatusMenuFixtureHost(session: session)
        } else if FixturePreviewOptions.showsAlert {
            AlertFixtureHost(session: session)
        } else if let state = FixturePreviewOptions.ruleState {
            RuleFixtureHost(session: session, state: state)
        } else {
            RiftWorkspaceView(session: session)
        }
#else
        RiftWorkspaceView(session: session)
#endif
    }
}

struct RiftWorkspaceView: View {
    @Bindable var session: AppSession
    @Environment(\.openSettings) private var openSettings
    /// Lives here because the sidebar shows it on every page.
    @State private var rules: RulesWorkspaceController

    init(session: AppSession) {
        self.session = session
        let model = RulesWorkspaceController(controlPlane: session.controlPlane)
        model.search = session.savedRulesSearch
        _rules = State(initialValue: model)
    }

    private var sidebarSelection: Binding<AppSidebarItem> {
        Binding {
            guard session.destination == .rules else { return .page(session.destination) }
            return rules.sidebarSelection.isFilter ? .page(.rules) : .collection(rules.sidebarSelection)
        } set: { item in
            switch item {
            case .page(let page):
                // Coming from a profile, group or blocklist, Rules shows every rule.
                if page == .rules, !rules.sidebarSelection.isFilter { rules.sidebarSelection = .filter(.all) }
                session.destination = page
            case .collection(let selection):
                rules.sidebarSelection = selection
                session.destination = .rules
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            RiftSidebarView(
                model: rules, reviewCount: session.review.count,
                selection: sidebarSelection, isPreview: session.isUIFixture
            )
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 280)
        } detail: {
            destinationView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { ModePicker(session: session) }
                }
                .environment(session)
        }
        .frame(minWidth: 1_000, minHeight: 600)
        .onOpenURL { url in
            let target = (url.host ?? url.pathComponents.dropFirst().first)?.lowercased()
            if url.scheme?.lowercased() == "rift", target == "settings" {
                openSettings()
            } else if let destination = AppDestination(deepLink: url) {
                session.destination = destination
                if target == "map", let search = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "search" })?.value {
                    session.requestedMapSearch = String(search.prefix(256))
                }
                if target == "activity" { session.showsConnectionTable = true }
            }
        }
#if DEBUG
        .task {
            if session.isUIFixture, FixturePreviewOptions.opensSettings { openSettings() }
        }
#endif
        // The sidebar's rules load at launch, which can fall in the middle of a
        // filter update. Load them again once the filter's state settles.
        .onChange(of: session.protectionStatus.state) { _, _ in
            Task { await rules.reload() }
        }
        .onChange(of: session.showingFilterStatus, initial: true) { _, showing in
            guard showing else { return }
            session.destination = .health
            session.showingFilterStatus = false
        }
    }

    @ViewBuilder
    private var destinationView: some View {
        switch session.destination {
        case .liveMap:
            LiveMapView(session: session)
        case .review:
            ReviewView(session: session)
        case .rules:
            RulesWorkspaceView(
                requestedSelection: Binding(
                    get: { session.requestedRuleIDs },
                    set: { session.requestedRuleIDs = $0 }
                ),
                artworkStore: session.applicationArtwork,
                isPreview: session.isUIFixture,
                setupIncomplete: !session.protectionStatus.canShowActivity,
                openStatus: { session.destination = .health },
                searchChanged: { session.savedRulesSearch = $0 },
                model: rules
            )
        case .health:
            RiftHealthView(session: session)
        }
    }
}

struct RiftNavigationCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let session: AppSession

    var body: some Commands {
        CommandMenu("Navigate") {
            ForEach(Array(AppDestination.allCases.enumerated()), id: \.element.id) { index, item in
                Button(item.title) { navigate(to: item) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
        }
    }

    private func navigate(to destination: AppDestination) {
        session.destination = destination
        openWindow(id: "main")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
