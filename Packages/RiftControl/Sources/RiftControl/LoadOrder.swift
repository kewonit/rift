/// Keeps a load that started earlier from replacing what a later one found,
/// when it's the last to finish.
public struct LoadOrder: Sendable {
    private var started = 0
    private var finished = 0

    public init() {}

    /// Call when a load starts, and keep the number for `finish`.
    public mutating func start() -> Int {
        started += 1
        return started
    }

    /// Whether to show what the load found. False when one that started later
    /// has already finished.
    public mutating func finish(_ load: Int) -> Bool {
        guard load > finished else { return false }
        finished = load
        return true
    }

    /// Ignores every load that has started so far.
    public mutating func dropAll() { finished = started }
}
