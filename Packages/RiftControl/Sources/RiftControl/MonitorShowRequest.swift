import Foundation

/// The next step in showing one connection that another part of Rift asked
/// for, such as Show in Rift. Decide it only from a list that was just loaded.
public enum MonitorShowRequest: Sendable, Equatable {
    /// The row to select.
    case select(String)
    /// Load all history without a search or filters, then ask again.
    case load(MonitorQueryState)
    /// All history is loaded and the connection isn't in it.
    case missing

    public static func next(
        eventID: String,
        query: MonitorQueryState,
        displayed: [MonitorDisplayRow],
        hierarchy: [MonitorHierarchyNode]
    ) -> MonitorShowRequest {
        if displayed.contains(where: { $0.source.id == eventID }),
           let node = MonitorHierarchyBuilder.node(forEventID: eventID, in: hierarchy) {
            return .select(node.id)
        }
        var open = query
        open.clearExcludingFilters()
        return open == query ? .missing : .load(open)
    }
}
