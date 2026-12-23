#if DEBUG
import Foundation
import os
import RiftControl
import RiftCore
import SwiftUI

/// Debug-only streaming workload for the `burst` fixture. It adds a rolling
/// window of synthetic connections that changes every second, so profiling and
/// screenshots exercise the same refresh path real traffic does.
enum MonitorFixtureStream {
    static let eventsPerSecond = 4
    static let retainedEvents = 360
    private static let started = Date()
    private static let cache = OSAllocatedUnfairLock<CachedRows>(initialState: CachedRows())

    private struct CachedRows: Sendable {
        var tick = -1
        var rows: [MonitorEventRow] = []
    }

    /// The streaming rows merged with `base`, newest first. Stream rows sit in
    /// the last 90 seconds before the fixture's fixed reference time, so they
    /// fall inside the default 10-minute window.
    static func rows(merging base: [MonitorEventRow], now: Date = Date()) -> [MonitorEventRow] {
        let tick = max(0, Int(now.timeIntervalSince(started) * Double(eventsPerSecond)))
        return cache.withLock { state in
            if state.tick == tick { return state.rows }
            let first = max(0, tick - retainedEvents + 1)
            let streamed = (first...tick).compactMap { index -> MonitorEventRow? in
                let age = Double(tick - index) / Double(eventsPerSecond)
                return try? MonitorFixtureData.makeRow(
                    index: 100_000 + index,
                    addressIndex: index % 240,
                    occurredAt: MonitorFixtureData.referenceNow.addingTimeInterval(-age)
                )
            }
            let merged = (streamed + base).sorted { $0.event.occurredAt > $1.event.occurredAt }
            state = CachedRows(tick: tick, rows: merged)
            return merged
        }
    }

    /// Signals new activity once a second, as the extension does under steady traffic.
    @MainActor
    static func startDriver(_ controller: ControlPlaneController) {
        Task { @MainActor [weak controller] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let controller else { return }
                controller.recordRuntimeActivity(true)
            }
        }
    }
}

// MARK: Long server names, for the `long-names` state

extension MonitorFixtureData {
    static let longNameStart = 200

    /// Names that are hard to show in a column, and one app with several
    /// servers. None has a rule, so all of them are on the Review page.
    static let longNames: [(FixtureApp, FixtureDestination)] = {
        let chrome = thirdParty("Google Chrome", team: "EQHXZ8M8AV")
        return [
            (chrome, .init(host: "accounts.google.com.sign-in.security-check.evil-site.ru", country: "RU")),
            (chrome, .init(host: "ec2-203-0-113-25.ap-northeast-1.compute.amazonaws.com", country: "JP")),
            (chrome, .init(host: "clients2.googleusercontent.com", country: "US")),
            (thirdParty("Visual Studio Code", team: "UBF8T346G9", executable: "Electron"),
             .init(host: "vscode-sync-insiders.trafficmanager.net", country: "BR")),
            (thirdParty("Figma", team: "T8RA8NE3B7"),
             .init(host: "figma-alpha-api.s3.us-west-2.amazonaws.com", country: "US")),
        ]
    }()

    static let longNameRows: [MonitorEventRow] = longNames.indices.compactMap { index in
        // Every 13th preview connection is one that no rule decided.
        try? makeRow(
            index: 1_300 + index * 13, addressIndex: longNameStart + index,
            occurredAt: referenceNow.addingTimeInterval(-Double(index) * 20 - 5)
        )
    }
}

// MARK: Launch options for the connections table and the Review page

extension FixturePreviewOptions {
    private static func value(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    static var showsEveryColumn: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture-all-columns")
    }

    static var grouping: MonitorLens? {
        switch value(after: "--ui-fixture-group") {
        case "app": .application
        case "server": .hostname
        case "domain": .domain
        case "country": .country
        case "none": .ungrouped
        default: nil
        }
    }

    /// Waits for the sample data to load, then for the list to draw it.
    @MainActor
    private static func wait(until ready: () -> Bool) async {
        for _ in 0..<50 where !ready() { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// Applies the search, filters and selection a preview asks for.
    @MainActor
    static func drive(_ feed: MonitorFeed) async {
        guard feed.session.isUIFixture else { return }
        for filter in (value(after: "--ui-fixture-filter") ?? "").split(separator: ",") {
            switch filter {
            case "blocked": feed.query.decision = .denied
            case "allowed": feed.query.decision = .allowed
            case "outgoing": feed.query.direction = .outgoing
            case "new": feed.query.showOnlyNewToday(true)
            case "month": feed.query.selectTimeFilter(.thirtyDays)
            default: break
            }
        }
        if let search = value(after: "--ui-fixture-search") { feed.query.search = search }
        guard let count = value(after: "--ui-fixture-select-count").flatMap(Int.init) else { return }
        await wait { !feed.hierarchy.isEmpty }
        feed.select(Set(feed.hierarchy.prefix(count).map(\.id)))
        guard let step = value(after: "--ui-fixture-decide") else { return }
        try? await Task.sleep(for: .milliseconds(500))
        feed.decide(.deny, feed.selectedNodes)
        guard step == "apply", let decision = feed.pendingBulkDecision else { return }
        feed.pendingBulkDecision = nil
        feed.apply(decision)
    }

    @MainActor
    static func drive(
        _ model: ReviewQueueModel,
        selection: Binding<Set<String>>,
        expanded: Binding<Set<String>>,
        decide: (FilterAction) -> Void,
        notNow: () -> Void
    ) async {
        guard MonitorFixtureData.isRequested else { return }
        await wait { !model.rows.isEmpty }
        if ProcessInfo.processInfo.arguments.contains("--ui-fixture-expand") {
            expanded.wrappedValue = Set(model.rows.filter { $0.children != nil }.map(\.id))
        }
        guard let count = value(after: "--ui-fixture-select-count").flatMap(Int.init) else { return }
        selection.wrappedValue = Set(model.rows.prefix(count).map(\.id))
        guard let step = value(after: "--ui-fixture-decide") else { return }
        try? await Task.sleep(for: .milliseconds(500))
        if step == "not-now" { notNow(); return }
        if step == "ask" || count == 1 { decide(.deny); return }
        let decided = selection.wrappedValue
        if let decision = ReviewRows.decision(.deny, for: ReviewRows.rows(withIDs: decided, in: model.rows)) {
            model.apply(decision)
        }
        selection.wrappedValue = ReviewRows.selection(afterDeciding: decided, in: model.rows).map { [$0] } ?? []
    }
}
#endif
