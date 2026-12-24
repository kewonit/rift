import RiftCore

/// The newest rule change, what reverses it, and which change a result line
/// is about.
///
/// Undo only ever reverses the newest change, and some changes post no line,
/// such as those on the Rules page. So a line keeps the generation its change
/// was saved as, and stops offering Undo once that isn't the newest.
public struct RuleChangeLog: Sendable, Equatable {
    /// Nil when there's nothing to undo.
    public private(set) var plan: RuleWorkspaceUndoPlan?
    /// Undoing the newest change would bring back one that was undone.
    public private(set) var isRedo = false
    /// The generation the newest change was saved as.
    public private(set) var newest: UInt64?
    /// The change that finished last, which is the one a line posted now is
    /// about. A newer change can be saved while the filter applies this one.
    public private(set) var finished: UInt64?

    public init() {}

    /// Call when a change is saved.
    public mutating func record(before: [Rule], after: [Rule], generation: UInt64, isRedo: Bool) {
        newest = generation
        plan = try? RuleWorkspaceUndoPlan(beforeMutation: before, afterMutation: after, expectedGeneration: generation)
        self.isRedo = isRedo && plan != nil
    }

    /// Call when the change saved as `generation` is done, right before its
    /// line is posted.
    public mutating func finish(_ generation: UInt64) { finished = generation }

    public func isNewest(_ generation: UInt64?) -> Bool { generation != nil && generation == newest }
}
