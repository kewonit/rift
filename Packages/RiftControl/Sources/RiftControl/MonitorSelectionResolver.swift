/// Decides what stays selected after the list is rebuilt, and which selected
/// rows an action applies to.
public enum MonitorSelectionResolver {
    /// The row someone picked always wins. A connection only stands in for it
    /// once that row is gone.
    public static func resolve(
        selectionID: String?,
        eventID: String?,
        in hierarchy: [MonitorHierarchyNode]
    ) -> String? {
        if let selectionID, MonitorHierarchyBuilder.node(withID: selectionID, in: hierarchy) != nil {
            return selectionID
        }
        guard let eventID else { return nil }
        return MonitorHierarchyBuilder.node(forEventID: eventID, in: hierarchy)?.id
    }

    /// The same for any number of rows. With several selected, a row that has
    /// left the list leaves the selection too, so an action never reaches a
    /// connection nobody can see.
    public static func resolve(
        selection: Set<String>,
        eventID: String?,
        in hierarchy: [MonitorHierarchyNode]
    ) -> Set<String> {
        guard selection.count > 1 else {
            return resolve(selectionID: selection.first, eventID: selection.isEmpty ? nil : eventID, in: hierarchy)
                .map { [$0] } ?? []
        }
        return Set(nodes(withIDs: selection, in: hierarchy).map(\.id))
    }

    /// The selected rows from the top of the list down.
    public static func nodes(
        withIDs ids: Set<String>,
        in hierarchy: [MonitorHierarchyNode]
    ) -> [MonitorHierarchyNode] {
        guard !ids.isEmpty else { return [] }
        var remaining = ids.count
        var found: [MonitorHierarchyNode] = []
        func visit(_ nodes: [MonitorHierarchyNode]) {
            for node in nodes {
                guard remaining > 0 else { return }
                if ids.contains(node.id) {
                    found.append(node)
                    remaining -= 1
                }
                if let children = node.children { visit(children) }
            }
        }
        visit(hierarchy)
        return found
    }

    /// Leaves out rows inside a group whose rule covers them. A group no rule
    /// can stand for, such as a country, covers nothing, so its rows stay.
    /// - Parameter covers: asked once for each row that's kept, in order.
    public static func withoutNested(
        _ nodes: [MonitorHierarchyNode],
        covers: (MonitorHierarchyNode) -> Bool
    ) -> [MonitorHierarchyNode] {
        // A group comes before its rows, and their IDs start with its ID.
        var kept: [MonitorHierarchyNode] = []
        var group: String?
        for node in nodes {
            if let group, node.id.hasPrefix(group + "/") { continue }
            kept.append(node)
            if covers(node) { group = node.id }
        }
        return kept
    }

    /// The groups that must be open for a connection's row to be visible.
    public static func ancestors(
        ofEventID eventID: String,
        in nodes: [MonitorHierarchyNode]
    ) -> [String] {
        for node in nodes {
            if node.eventID == eventID { return [] }
            guard node.eventIDs.contains(eventID), let children = node.children else { continue }
            return [node.id] + ancestors(ofEventID: eventID, in: children)
        }
        return []
    }
}
