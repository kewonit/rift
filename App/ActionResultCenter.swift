import Foundation
import Observation
import RiftControl
import SwiftUI

/// What the last rule action did, shown once wherever the person is working.
@MainActor
@Observable
final class ActionResultCenter {
    struct Result: Identifiable, Equatable {
        enum Tone { case success, pending, failure }
        let id = UUID()
        let message: String
        let tone: Tone
        let ruleIDs: Set<UUID>
        /// Reverses something that isn't a rule change.
        let undo: (@MainActor () -> Void)?
        /// The generation of the rule change this line is about, when it can
        /// be undone.
        fileprivate let change: UInt64?
        fileprivate let ruleChanges: RuleChangeHistory

        /// Undo reverses the newest rule change, so a line stops offering it
        /// once another is saved, even one that posts no line of its own.
        @MainActor var offersUndo: Bool { ruleChanges.isNewest(change) }

        static func == (lhs: Result, rhs: Result) -> Bool { lhs.id == rhs.id }
    }

    private(set) var current: Result?
    @ObservationIgnored private let ruleChanges: RuleChangeHistory
    @ObservationIgnored private var clearTask: Task<Void, Never>?
    @ObservationIgnored private var lockNoticeUntil: Date?

    init(ruleChanges: RuleChangeHistory) { self.ruleChanges = ruleChanges }

    /// - Parameter offersUndo: the line is about the rule change that just
    ///   finished, and can undo it.
    /// - Parameter saved: the change the line is about, when another one may
    ///   have finished since.
    func post(
        _ message: String,
        tone: Result.Tone = .success,
        ruleIDs: Set<UUID> = [],
        offersUndo: Bool = false,
        saved: RuleChangeHistory.Saved? = nil,
        undo: (@MainActor () -> Void)? = nil
    ) {
        // When the lock refuses a change, the page that asked often follows
        // with its own "couldn't change" line. The lock's reason stays.
        if message == ConfigurationLockCopy.lockedMessage {
            lockNoticeUntil = Date().addingTimeInterval(2)
        } else if tone == .failure, let until = lockNoticeUntil, Date() < until {
            return
        }
        let result = Result(
            message: message, tone: tone, ruleIDs: saved?.ruleIDs ?? ruleIDs, undo: undo,
            change: saved.map(\.generation) ?? (offersUndo ? ruleChanges.finished : nil), ruleChanges: ruleChanges
        )
        current = result
        AccessibilityNotification.Announcement(message).post()
        clearTask?.cancel()
        // Something that still needs attention stays until it's dismissed.
        guard tone == .success else { return }
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, self?.current?.id == result.id else { return }
            self?.current = nil
        }
    }

    func dismiss() {
        clearTask?.cancel()
        current = nil
    }
}

/// Shows the last action's result in one line at the bottom of the window.
struct ActionResultBar: View {
    @Bindable var session: AppSession

    private var controller: ControlPlaneController { session.controlPlane }
    private var center: ActionResultCenter { controller.actionResults }

    var body: some View {
        if let result = center.current {
            Divider()
            RiftMessageBar(message: result.message, kind: result.tone == .success ? .information : .problem) {
                if let undo = result.undo {
                    Button("Undo") { center.dismiss(); undo() }
                } else if result.offersUndo, controller.canUndoRuleChange {
                    Button(controller.ruleChanges.isRedo ? "Redo" : "Undo") { session.undoRuleChange() }
                }
                if !result.ruleIDs.isEmpty {
                    Button("Show Rule") { showRules(result.ruleIDs) }
                }
                Button("Dismiss", action: center.dismiss)
            }
        }
    }

    private func showRules(_ ids: Set<UUID>) {
        session.requestedRuleIDs = ids
        session.destination = .rules
        center.dismiss()
    }
}
