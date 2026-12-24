import Foundation
import Observation
import RiftControl
import RiftCore
import RiftIPC

/// Gathers what the menu bar menu shows. Profiles and temporary rules stay
/// up to date while it's closed, so it opens complete. Recently blocked
/// connections are read as it opens.
@MainActor
@Observable
final class StatusMenuModel {
    static let recentlyBlockedKey = "statusRecentLimit"

    private var profiles: [StatusMenu.Profile] = []
    private var activeProfileID: UUID?
    private var temporaryRules: [StatusMenu.TemporaryRule] = []
    private(set) var recentlyBlocked: [StatusMenu.BlockedConnection] = []
    /// The connections behind `recentlyBlocked`, for making a rule from one.
    @ObservationIgnored private(set) var rows: [String: MonitorEventRow] = [:]
    @ObservationIgnored let session: AppSession
    @ObservationIgnored private var profileLoads = LoadOrder()
    @ObservationIgnored private var temporaryRuleLoads = LoadOrder()
    @ObservationIgnored private var blockedLoads = LoadOrder()

    private var controller: ControlPlaneController { session.controlPlane }

    init(session: AppSession) { self.session = session }

    var menu: StatusMenu { StatusMenu(state, now: now) }

    /// The mode in effect, or the saved one while the filter can't confirm it.
    var mode: OperationMode? {
        switch session.protectionStatus.state {
        case .active(let mode): mode
        case .configurationUnreadable, .modeUnknown: nil
        default: controller.currentMode == .degradedFallback ? nil : controller.currentMode
        }
    }

    var waitingConnections: Int {
#if DEBUG
        if session.isUIFixture { return FixturePreviewOptions.statusInputs?.waitingPrompts ?? 0 }
#endif
        return controller.pendingPrompts.count
    }

    private var state: StatusMenu.State {
        var state = StatusMenu.State(status: session.protectionStatus, mode: mode)
        state.profiles = profiles
        state.activeProfileID = activeProfileID
        state.waitingConnections = waitingConnections
        state.appsToReview = session.review.count
        state.recentlyBlocked = recentlyBlocked
        state.recentlyBlockedLimit = recentlyBlockedLimit
        state.recordsHistory = !controller.isMinimalActivity
        state.temporaryRules = temporaryRules
        state.isLocked = ConfigurationLock.shared.isLocked
        state.isReady = session.isUIFixture || controller.desiredPolicyTuple != nil
        return state
    }

    private var recentlyBlockedLimit: Int {
        let stored = UserDefaults.standard.object(forKey: Self.recentlyBlockedKey) as? Int
        return min(max(stored ?? 5, 0), RecentlyBlocked.maximum)
    }

    private var now: Date {
#if DEBUG
        if session.isUIFixture { return MonitorFixtureData.referenceNow }
#endif
        return Date()
    }

    // MARK: Loading

    func loadConfiguration() async {
#if DEBUG
        if session.isUIFixture {
            let configuration = MonitorFixtureData.ruleWorkspaceSnapshot.configuration
            profiles = configuration.profiles.map { StatusMenu.Profile(id: $0.id, name: $0.name) }
            activeProfileID = configuration.activeProfileID
            temporaryRules = await named(configuration.rules.filter { $0.expiresAt != nil })
            return
        }
#endif
        let profileLoad = profileLoads.start(), ruleLoad = temporaryRuleLoads.start()
        guard let definitions = try? await controller.policyDefinitions() else { return }
        if profileLoads.finish(profileLoad) {
            profiles = definitions.profiles.map { StatusMenu.Profile(id: $0.id, name: $0.name) }
            activeProfileID = definitions.active
        }
        let rules = await named(controller.runningTemporaryRules(now: Date()))
        if temporaryRuleLoads.finish(ruleLoad) { temporaryRules = rules }
    }

    func loadRecentlyBlocked() async {
        let load = blockedLoads.start()
        let found = await blockedRows()
        var connections: [StatusMenu.BlockedConnection] = []
        for row in found {
            let identity = row.event.flow.sourceAppIdentity ?? row.event.flow.sourceProcessIdentity
            connections.append(StatusMenu.BlockedConnection(
                id: row.id, app: await name(of: identity), server: RecentlyBlocked.server(row),
                canAllow: !MonitorRuleScope.options(for: [row]).isEmpty
            ))
        }
        guard blockedLoads.finish(load) else { return }
        rows = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if recentlyBlocked != connections { recentlyBlocked = connections }
    }

    private func blockedRows() async -> [MonitorEventRow] {
#if DEBUG
        if session.isUIFixture { return RecentlyBlocked.rows(in: MonitorFixtureData.rows, limit: recentlyBlockedLimit) }
#endif
        return await controller.recentlyBlocked(limit: recentlyBlockedLimit)
    }

    /// With history off, nothing is kept once the menu closes.
    func releaseActivity() {
        guard controller.isMinimalActivity else { return }
        blockedLoads.dropAll()
        rows = [:]
        recentlyBlocked = []
    }

    private func named(_ rules: [Rule]) async -> [StatusMenu.TemporaryRule] {
        var result: [StatusMenu.TemporaryRule] = []
        for rule in rules {
            let app = switch rule.process {
            case .anyProcess: String(localized: "Any app")
            case .exact(let identity), .appViaHelper(let identity, _): await name(of: identity)
            }
            if let value = StatusMenu.TemporaryRule(rule, app: app) { result.append(value) }
        }
        return result
    }

    /// The app's verified name, or what its signature or path says.
    func name(of identity: ProcessIdentity?) async -> String {
        if let identity, let name = await session.applicationArtwork.artwork(for: identity)?.displayName { return name }
        if case .unsigned(let path, _) = identity { return URL(fileURLWithPath: path).lastPathComponent }
        return MonitorQuery.identityLabel(identity)
    }
}

extension ControlPlaneController {
    /// What was blocked over the last day, newest first: from history and
    /// what isn't saved yet, or from the few connections in memory while
    /// history is off.
    func recentlyBlocked(limit: Int) async -> [MonitorEventRow] {
        if isMinimalActivity { return RecentlyBlocked.rows(in: recentActivityRows, limit: limit) }
        let saved = (try? await history?.recentlyBlocked(limit: limit, since: Date().addingTimeInterval(-86_400))) ?? []
        return RecentlyBlocked.rows(
            in: transientHistory.page(limit: TransientHistoryBuffer.maximumFlows) + saved, limit: limit
        )
    }

    func markRecentDenyViewed() {
        recentDenyTask?.cancel()
        recentDenyUntil = nil
        recentDenyVisible = false
    }

    func refreshCurrentMode(_ mode: OperationMode) { currentMode = mode }

    func recordRecentDeny(from events: [RuntimeEvent]) {
        guard let deniedAt = events.lazy
            .filter({ $0.kind == .decision && $0.action == .deny })
            .map(\.occurredAt)
            .max() else { return }
        recordRecentDeny(at: deniedAt)
    }

    /// Marks the menu bar icon for half a minute after a block.
    func recordRecentDeny(at deniedAt: Date) {
        let expiry = deniedAt.addingTimeInterval(30)
        guard expiry > Date() else { return }
        recentDenyUntil = expiry
        if !recentDenyVisible { recentDenyVisible = true }
        recentDenyTask?.cancel()
        recentDenyTask = Task { [weak self] in
            let delay = max(0, expiry.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, self?.recentDenyUntil == expiry else { return }
            self?.recentDenyUntil = nil
            self?.recentDenyVisible = false
        }
    }
}
