import Foundation
import Observation
import RiftControl
import RiftCore

/// The last rule change and how to reverse it, shared by the Map, alerts and
/// the Rules page. It holds one step, because an undo only applies to the exact
/// rules it was made from.
@MainActor
@Observable
final class RuleChangeHistory {
    private var log = RuleChangeLog()
    private(set) var name = ""
    /// Changes when rules change, so views showing rule state can refresh.
    private(set) var revision = 0
    var isRunning = false
    @ObservationIgnored var nextChangeName: String?

    var plan: RuleWorkspaceUndoPlan? { log.plan }
    var isRedo: Bool { log.isRedo }
    /// The change a result line posted now is about.
    var finished: UInt64? { log.finished }
    func isNewest(_ generation: UInt64?) -> Bool { log.isNewest(generation) }

    /// One saved change, for a result line that is posted after more work.
    struct Saved {
        let generation: UInt64?
        let ruleIDs: Set<UUID>
    }

    /// Read this right after saving, before anything else can be saved.
    var saved: Saved {
        Saved(generation: finished, ruleIDs: isNewest(finished) ? plan?.affectedRuleIDs ?? [] : [])
    }

    var title: String { isRedo ? String(localized: "Redo \(name)") : String(localized: "Undo \(name)") }

    func record(before: [Rule], after: [Rule], generation: UInt64, isRedo: Bool) {
        revision += 1
        let changeName = nextChangeName ?? String(localized: "Rule Change")
        nextChangeName = nil
        log.record(before: before, after: after, generation: generation, isRedo: isRedo)
        name = log.plan == nil ? "" : changeName
    }

    /// Call when a recorded change is done and its result line can be posted.
    func finish(_ generation: UInt64) { log.finish(generation) }

#if DEBUG
    /// Previews save no rules, so their changes have made-up generations.
    func noteChange() {
        let generation = (log.newest ?? 0) + 1
        record(before: [], after: [], generation: generation, isRedo: false)
        finish(generation)
    }
#endif
}
