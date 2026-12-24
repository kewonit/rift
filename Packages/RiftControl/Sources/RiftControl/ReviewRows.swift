import Foundation
import RiftCore

/// One line on the Review page: an app with no rule, one of its servers, or a
/// server whose alert nobody answered. An app always shows a count and opens
/// to its servers, so it never looks like a server.
public struct ReviewRow: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case app, server, unanswered }

    public enum Outcome: Int, Sendable, Hashable {
        case blockedUnanswered, allowedUnanswered, allowedNoRule

        public var title: String {
            switch self {
            case .allowedNoRule: String(localized: "Allowed, no rule", bundle: .module)
            case .allowedUnanswered: String(localized: "Allowed, nobody answered", bundle: .module)
            case .blockedUnanswered: String(localized: "Blocked, nobody answered", bundle: .module)
            }
        }
    }

    public let id: String
    public let kind: Kind
    public let identity: ProcessIdentity
    public let app: String
    /// A server name, or how many there are.
    public let server: String
    public let outcome: Outcome
    public let times: Int
    public let lastSeen: Date
    /// The latest connection to each server.
    public let connections: [MonitorEventRow]
    public internal(set) var children: [ReviewRow]?
    /// What Not Now remembers.
    public let dismissalKey: String

    /// Sorts by the word shown.
    public var outcomeTitle: String { outcome.title }

    /// The tooltip for the server: its full name, or the names behind a count.
    public var serverHelp: String {
        guard let children else { return server }
        let names = children.prefix(20).map(\.server)
        let rest = children.count - names.count
        let more = rest > 0 ? [String(localized: "and \(rest) more", bundle: .module, comment: "Ends a list of servers")] : []
        return (names + more).joined(separator: "\n")
    }
}

public enum ReviewRows {
    /// Newest first, with an app's servers listed under it.
    /// - Parameter names: app names on screen, by identity.
    public static func build(
        _ queue: ReviewQueue,
        names: [ProcessIdentity: String] = [:]
    ) -> [ReviewRow] {
        func name(_ identity: ProcessIdentity) -> String {
            DisplaySanitizer.plainText(names[identity] ?? MonitorQuery.identityLabel(identity))
        }
        let apps = queue.apps.map { app -> ReviewRow in
            let servers = app.destinations.map { destination in
                ReviewRow(
                    id: "server:" + app.id + "\n" + destination.host, kind: .server, identity: app.identity,
                    app: name(app.identity), server: DisplaySanitizer.plainText(destination.host),
                    outcome: .allowedNoRule, times: destination.count, lastSeen: destination.lastSeen,
                    connections: [destination.row], children: nil,
                    dismissalKey: ReviewQueue.serverKey(app: app.id, host: destination.host)
                )
            }
            return ReviewRow(
                id: "app:" + app.id, kind: .app, identity: app.identity, app: name(app.identity),
                server: servers.count == 1 ? String(localized: "1 server", bundle: .module)
                    : String(localized: "\(servers.count) servers", bundle: .module),
                outcome: .allowedNoRule, times: servers.reduce(0) { $0 + $1.times }, lastSeen: app.lastSeen,
                connections: app.destinations.map(\.row), children: servers,
                dismissalKey: app.id
            )
        }
        let unanswered = queue.unanswered.map { item in
            ReviewRow(
                id: "unanswered:" + item.id, kind: .unanswered, identity: item.identity, app: name(item.identity),
                server: DisplaySanitizer.plainText(item.host),
                outcome: item.row.event.outcome == .blocked ? .blockedUnanswered : .allowedUnanswered,
                times: item.count, lastSeen: item.lastSeen, connections: [item.row], children: nil,
                dismissalKey: item.id
            )
        }
        return (apps + unanswered).sorted { ($0.lastSeen, $1.id) > ($1.lastSeen, $0.id) }
    }

    /// The rows as the table lists them, with each app's servers in the same
    /// order.
    public static func sorted(_ rows: [ReviewRow], by order: [KeyPathComparator<ReviewRow>]) -> [ReviewRow] {
        rows.sorted(using: order).map { row in
            var row = row
            row.children = row.children?.sorted(using: order)
            return row
        }
    }

    /// The selected rows from the top of the list down, without servers whose
    /// app is also selected.
    public static func rows(withIDs ids: Set<String>, in rows: [ReviewRow]) -> [ReviewRow] {
        rows.flatMap { row -> [ReviewRow] in
            if ids.contains(row.id) { return [row] }
            return (row.children ?? []).filter { ids.contains($0.id) }
        }
    }

    /// One line for each server, for the clipboard.
    public static func copyText(_ rows: [ReviewRow]) -> String {
        rows.flatMap { $0.children ?? [$0] }.map { "\($0.app) → \($0.server)" }.joined(separator: "\n")
    }

    /// The row to select once `ids` have been decided: the next one down, or
    /// the last one left. Servers count only while one of them is selected,
    /// because their app may be closed.
    /// - Parameters:
    ///   - rows: in the order the table lists them.
    ///   - addsRules: a rule for an app also decides the app's other rows. Not
    ///     Now leaves them.
    public static func selection(
        afterDeciding ids: Set<String>,
        in rows: [ReviewRow],
        addsRules: Bool = true
    ) -> String? {
        let order = rows.flatMap { row -> [(id: String, app: String)] in
            let children = row.children ?? []
            guard !ids.contains(row.id), children.contains(where: { ids.contains($0.id) }) else {
                return [(row.id, row.id)]
            }
            return [(row.id, row.id)] + children.map { ($0.id, row.id) }
        }
        guard let last = order.lastIndex(where: { ids.contains($0.id) }) else { return nil }
        let decidedApps = Set(rows.filter { addsRules && $0.kind == .app && ids.contains($0.id) }.map(\.identity))
        // An app whose servers are all decided leaves the list with them.
        let gone = Set(rows.filter { row in
            ids.contains(row.id) || decidedApps.contains(row.identity)
                || row.children.map { $0.allSatisfy { ids.contains($0.id) } } ?? false
        }.map(\.id))
        func remains(_ entry: (id: String, app: String)) -> Bool {
            !ids.contains(entry.id) && !gone.contains(entry.app)
        }
        return (order[(last + 1)...].first(where: remains) ?? order[..<last].last(where: remains))?.id
    }

    /// The rules the rows need: the whole app for an app, and the domain for a
    /// server when it has one.
    public static func decision(
        _ action: FilterAction,
        for rows: [ReviewRow],
        suffixes: PublicSuffixList = .shared
    ) -> MonitorBulkDecision? {
        var names: [ProcessIdentity: String] = [:]
        var leftOut = 0
        // No rule covers all of an app's incoming connections, so an app with
        // nothing else is decided one address at a time.
        let decided = rows.flatMap { row in
            target(for: row, suffixes: suffixes) == nil ? row.children ?? [row] : [row]
        }
        let items = decided.compactMap { row -> MonitorBulkDecision.Item? in
            names[row.identity] = row.app
            guard let target = target(for: row, suffixes: suffixes) else {
                leftOut += 1
                return nil
            }
            return MonitorBulkDecision.Item(
                row: target.connection, breadth: target.breadth, server: row.server, suffixes: suffixes
            )
        }
        return MonitorBulkDecision(action: action, items: items, leftOut: leftOut) { row in
            let flow = row.event.flow
            return (flow.sourceAppIdentity ?? flow.sourceProcessIdentity).flatMap { names[$0] }
                ?? MonitorQuery.applicationLabel(row)
        }
    }

    /// The newest connection a rule for the row can be made from, and what the
    /// rule covers. Nil when no single rule can stand for the row.
    public static func target(
        for row: ReviewRow,
        suffixes: PublicSuffixList = .shared
    ) -> (connection: MonitorEventRow, breadth: MonitorRuleBreadth)? {
        for connection in row.connections {
            if let breadth = breadth(for: row.kind, connection: connection, suffixes: suffixes) {
                return (connection, breadth)
            }
        }
        return nil
    }

    public static func breadth(
        for kind: ReviewRow.Kind,
        connection: MonitorEventRow,
        suffixes: PublicSuffixList = .shared
    ) -> MonitorRuleBreadth? {
        let options = MonitorRuleScope.options(for: [connection], suffixes: suffixes)
        let preferred: [MonitorRuleBreadth] = kind == .app
            ? [.allDestinations] : [.thisDomain, .thisHost, .exactConnection]
        return preferred.first(where: options.contains)
    }
}
