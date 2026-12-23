import Foundation

/// The words for Not Now, which hides rows on the Review page. What brings a
/// row back depends on what it is.
public enum ReviewNotNow {
    /// The result line after the rows are hidden.
    public static func message(for rows: [ReviewRow]) -> String {
        guard rows.count == 1, let row = rows.first else {
            let apps = rows.filter { $0.kind == .app }.count
            let servers = rows.count - apps
            if servers == 0 {
                return String(localized: "\(apps) apps are hidden until they connect to a new server.", bundle: .module)
            }
            var parts: [String] = []
            if apps > 0 { parts.append(apps == 1 ? String(localized: "1 app", bundle: .module) : String(localized: "\(apps) apps", bundle: .module)) }
            parts.append(servers == 1 ? String(localized: "1 server", bundle: .module) : String(localized: "\(servers) servers", bundle: .module))
            return String(localized: "\(parts.formatted(.list(type: .and))) are hidden from Review.", bundle: .module, comment: "The value is like “2 apps and 3 servers”")
        }
        return switch row.kind {
        case .app: String(localized: "\(row.app) is hidden until it connects to a new server.", bundle: .module)
        case .server: String(localized: "\(row.server) is hidden from Review for \(row.app).", bundle: .module, comment: "A server, then an app")
        case .unanswered: String(localized: "\(row.server) is hidden until another alert for it goes unanswered.", bundle: .module)
        }
    }

    /// The button's tooltip for the selected rows.
    public static func help(for rows: [ReviewRow]) -> String {
        let kinds = Set(rows.map(\.kind))
        guard kinds.count == 1, let kind = kinds.first else {
            return String(localized: "Hide the selected rows (N)", bundle: .module)
        }
        return switch (kind, rows.count == 1) {
        case (.app, true): String(localized: "Hide this app until it connects to a new server (N)", bundle: .module)
        case (.app, false): String(localized: "Hide these apps until they connect to a new server (N)", bundle: .module)
        case (.server, true): String(localized: "Stop listing this server for this app (N)", bundle: .module)
        case (.server, false): String(localized: "Stop listing these servers for their apps (N)", bundle: .module)
        case (.unanswered, true): String(localized: "Hide this server until another alert for it goes unanswered (N)", bundle: .module)
        case (.unanswered, false): String(localized: "Hide these servers until another alert for them goes unanswered (N)", bundle: .module)
        }
    }

    /// Why the page is empty.
    /// - Parameters:
    ///   - hidesRows: Not Now hides something that would be listed.
    ///   - isWatching: Rift never asks in the current mode.
    public static func emptyMessage(hidesRows: Bool, isWatching: Bool) -> String {
        let reason = hidesRows
            ? String(localized: "You chose Not Now for everything that’s left.", bundle: .module)
            : String(localized: "Every app that connected has a rule.", bundle: .module)
        guard isWatching else { return reason }
        return reason + " " + String(localized: "To be asked about new connections, switch to Ask Me.", bundle: .module)
    }
}
