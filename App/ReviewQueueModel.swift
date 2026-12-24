import Foundation
import Observation
import RiftControl
import RiftCore
import UserNotifications

/// The Review list: apps that connected with no rule over the last week,
/// and connections whose alert went unanswered. It reads history, so it has
/// something to show in Allow and Watch, where nothing ever asks.
@MainActor
@Observable
final class ReviewQueueModel {
    static let window: TimeInterval = 7 * 86_400
    /// How long Allow and Watch runs before Rift suggests a review.
    static let firstReviewDelay: TimeInterval = 86_400
    nonisolated static let notificationKey = "review"

    private enum Key {
        static let dismissed = "reviewDismissedApps"
        static let watchingSince = "reviewWatchingSince"
        static let notified = "reviewSuggested"
    }

    private(set) var queue = ReviewQueue(apps: [], unanswered: [])
    /// The queue as the page lists it, with app names as macOS shows them.
    private(set) var rows: [ReviewRow] = []
    private(set) var loaded = false
    /// Not Now hides something that would be listed.
    private(set) var hidesRows = false
    private(set) var isApplying = false

    @ObservationIgnored private weak var session: AppSession?
    @ObservationIgnored private var dismissed: [String: Date]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var refreshing = false
    /// Something changed since the running refresh read it.
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private var lastDecision: Task<Void, Never>?
    @ObservationIgnored private var openDecisions = 0
    @ObservationIgnored private var names: [ProcessIdentity: String] = [:]

    /// The time the page counts from. Previews use the sample data's own clock.
    var now: Date {
#if DEBUG
        if MonitorFixtureData.isRequested { return MonitorFixtureData.referenceNow }
#endif
        return Date()
    }

    var count: Int { queue.apps.count + queue.unanswered.count }

    init() {
#if DEBUG
        if MonitorFixtureData.isRequested { dismissed = [:]; return }
#endif
        let data = UserDefaults.standard.data(forKey: Key.dismissed)
        dismissed = data.flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }

    /// Refreshes every few minutes. Safe to call more than once.
    func start(session: AppSession) {
        self.session = session
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(session.isUIFixture ? 1 : 20))
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(5 * 60))
            }
        }
    }

    /// Reads the queue again. A refresh that's asked for while one runs starts
    /// when that one ends, so the page never keeps what was read before a
    /// change.
    func refresh() async {
        guard let controlPlane = session?.controlPlane else { return }
        needsRefresh = true
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        while needsRefresh {
            needsRefresh = false
            await loadQueue(from: controlPlane)
        }
    }

    private func loadQueue(from controlPlane: ControlPlaneController) async {
        let rows = await loadRows(from: controlPlane)
        let candidates = ReviewQueue.candidates(in: rows)
        let coverage = (try? await controlPlane.monitorRuleCoverage(for: candidates)) ?? [:]
        let undecided = candidates.filter { (coverage[$0.id]?.state ?? .noRule) == .noRule }.map(\.id)
        guard !needsRefresh else { return }
        queue = ReviewQueue.build(rows: rows, stillUndecided: Set(undecided), dismissed: dismissed)
        await loadNames()
        guard !needsRefresh else { return }
        self.rows = ReviewRows.build(queue, names: names)
        hidesRows = queue.isEmpty && !dismissed.isEmpty
            && !ReviewQueue.build(rows: rows, stillUndecided: Set(undecided), dismissed: [:]).isEmpty
        loaded = true
        suggestReviewIfDue(mode: controlPlane.currentMode)
    }

    private func loadNames() async {
        guard let artwork = session?.applicationArtwork else { return }
        for identity in Set(queue.apps.map(\.identity) + queue.unanswered.map(\.identity)) where names[identity] == nil {
            names[identity] = await artwork.artwork(for: identity)?.displayName
        }
    }

    /// Not Now: hides an app's row until it connects to a new server, one of
    /// its servers for good, and an unanswered alert until there's another.
    func dismiss(_ rows: [ReviewRow]) {
        guard !rows.isEmpty else { return }
        let before = rows.map { ($0.dismissalKey, dismissed[$0.dismissalKey]) }
        for row in rows { dismissed[row.dismissalKey] = now }
        saveDismissed()
        session?.controlPlane.actionResults.post(ReviewNotNow.message(for: rows)) { [weak self] in
            guard let self else { return }
            for (key, date) in before { dismissed[key] = date }
            saveDismissed()
        }
    }

    private func saveDismissed() {
        if session?.isUIFixture != true, let data = try? JSONEncoder().encode(dismissed) {
            UserDefaults.standard.set(data, forKey: Key.dismissed)
        }
        Task { await refresh() }
    }

    /// Allows or blocks an app everywhere, or a server for its app. False when
    /// no single rule can do that, so nothing was decided.
    func decide(_ action: FilterAction, _ row: ReviewRow) -> Bool {
        guard !isApplying, let target = ReviewRows.target(for: row) else { return false }
        apply(action, row: target.connection, breadth: target.breadth, name: row.app)
        return true
    }

    func reportUndecided(_ app: String) {
        session?.controlPlane.actionResults.post(String(localized: "Rift can’t add a rule for \(app)."), tone: .failure)
    }

    /// Several rows, as one change.
    func apply(_ decision: MonitorBulkDecision) {
        run { await $0.applyAndReport(decision) }
    }

    /// Saves one decision after another. One from a notification can arrive
    /// while the page saves its own, and each needs the rules the one before
    /// it left.
    private func run(_ decision: @escaping @MainActor (ControlPlaneController) async -> Void) {
        guard let controlPlane = session?.controlPlane else { return }
        let earlier = lastDecision
        openDecisions += 1
        isApplying = true
        lastDecision = Task {
            await earlier?.value
            await decision(controlPlane)
            openDecisions -= 1
            isApplying = openDecisions > 0
            Task { await refresh() }
        }
    }

    /// Allows or blocks a connection's server, by domain when it has one, as a
    /// notification's buttons do.
    func decide(_ action: FilterAction, destinationOf row: MonitorEventRow, name: String) {
        guard let breadth = ReviewRows.breadth(for: .server, connection: row) else {
            reportUndecided(name)
            return
        }
        apply(action, row: row, breadth: breadth, name: name)
    }

    private func apply(
        _ action: FilterAction,
        row: MonitorEventRow,
        breadth: MonitorRuleBreadth,
        name: String
    ) {
        run { controlPlane in
            let results = controlPlane.actionResults
            do {
                let change = try await controlPlane.applyMonitorRule(
                    for: row, action: action, breadth: breadth, duration: .always
                )
                let sentence = RulePlainLanguage.change(
                    action: action,
                    application: name,
                    destination: MonitorRuleScope.phrase(
                        breadth, host: ReviewQueue.destinationLabel(row),
                        domain: MonitorRuleScope.domain(for: row)?.ascii
                    ),
                    port: nil,
                    incoming: row.event.flow.direction == .incoming,
                    lasting: nil
                )
                if let result = change.result {
                    results.post(
                        result.requiresAttention ? "\(sentence) \(result.message)" : sentence,
                        tone: result.requiresAttention ? .pending : .success,
                        ruleIDs: change.ruleIDs, offersUndo: true
                    )
                } else {
                    results.post(action == .deny ? String(localized: "This is already blocked.") : String(localized: "This is already allowed."), ruleIDs: change.ruleIDs)
                }
            } catch ControlPlaneController.RuleCommandError.elevatedOverrideRequiresConfirmation {
                results.post(String(localized: "A blocklist blocks part of this. To allow it, use the Map."), tone: .failure)
            } catch ControlPlaneController.RuleCommandError.overriddenByRule(let ruleID) {
                results.post(
                    String(localized: "Nothing changed, because another rule still decides this connection."),
                    tone: .failure, ruleIDs: ruleID.map { [$0] } ?? []
                )
            } catch {
                results.post(String(localized: "The rule wasn’t added. Try again after Rift reconnects."), tone: .failure)
            }
        }
    }

    private func loadRows(from controlPlane: ControlPlaneController) async -> [MonitorEventRow] {
#if DEBUG
        if session?.isUIFixture == true {
            let start = now.addingTimeInterval(-Self.window)
            return MonitorFixtureData.rows.filter { $0.event.occurredAt >= start }
        }
#endif
        guard controlPlane.persistentHistoryEnabled, let history = controlPlane.history,
              let window = MonitorTimeWindow(start: Date().addingTimeInterval(-Self.window), end: nil) else {
            return controlPlane.recentActivityRows
        }
        return (try? await history.monitorSnapshot(maximum: 50_000, window: window).rows) ?? []
    }

    /// After a day in Allow and Watch, suggests a review once.
    private func suggestReviewIfDue(mode: OperationMode) {
        let defaults = UserDefaults.standard
        guard mode == .silentAllow else {
            defaults.removeObject(forKey: Key.watchingSince)
            return
        }
        let now = Date()
        guard let since = defaults.object(forKey: Key.watchingSince) as? Date else {
            defaults.set(now, forKey: Key.watchingSince)
            return
        }
        guard now.timeIntervalSince(since) >= Self.firstReviewDelay,
              !defaults.bool(forKey: Key.notified), !queue.apps.isEmpty else { return }
        defaults.set(true, forKey: Key.notified)
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Review what connected")
        let apps = queue.apps.count
        content.body = String(localized: "\(apps) apps connected with no rule. Allow or block each one.")
        content.userInfo = [Self.notificationKey: true]
        let request = UNNotificationRequest(identifier: "rift-review", content: content, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
}
