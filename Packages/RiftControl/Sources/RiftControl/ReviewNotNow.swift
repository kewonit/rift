import Foundation

/// The words for Not Now, which hides rows on the Review page. What brings a
/// row back depends on what it is. An app can have more than one row, so the
/// words never say that the app itself is hidden.
public enum ReviewNotNow {
    /// The result line after the rows are hidden.
    public static func message(for rows: [ReviewRow]) -> String {
        guard rows.count == 1, let row = rows.first else {
            return String(localized: "\(rows.count) rows are hidden from Review.", bundle: .module)
        }
        return switch row.kind {
        case .app: String(localized: "\(row.app)’s connections with no rule are hidden until it connects to a new server.", bundle: .module)
        case .server: String(localized: "\(row.server) is hidden from Review for \(row.app).", bundle: .module, comment: "A server, then an app")
        case .unanswered: String(localized: "\(row.app)’s unanswered alerts for \(row.server) are hidden until there’s a new one.", bundle: .module, comment: "An app, then a server")
        }
    }

    /// The button's tooltip for the selected rows.
    public static func help(for rows: [ReviewRow]) -> String {
        let kinds = Set(rows.map(\.kind))
        guard kinds.count == 1, let kind = kinds.first else {
            return String(localized: "Hide the selected rows (N)", bundle: .module)
        }
        return switch (kind, rows.count == 1) {
        case (.app, true): String(localized: "Hide this row until the app connects to a new server (N)", bundle: .module)
        case (.app, false): String(localized: "Hide these rows until their apps connect to a new server (N)", bundle: .module)
        case (.server, true): String(localized: "Stop listing this server for this app (N)", bundle: .module)
        case (.server, false): String(localized: "Stop listing these servers for their apps (N)", bundle: .module)
        case (.unanswered, true): String(localized: "Hide this row until another alert for the server goes unanswered (N)", bundle: .module)
        case (.unanswered, false): String(localized: "Hide these rows until another alert for their servers goes unanswered (N)", bundle: .module)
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
