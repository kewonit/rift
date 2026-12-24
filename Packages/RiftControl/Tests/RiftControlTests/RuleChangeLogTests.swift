import Foundation
import RiftCore
import Testing
@testable import RiftControl

private func rule(_ note: String) throws -> Rule {
    try Rule(
        id: UUID(), lineageID: UUID(uuidString: "00000000-0000-0000-0000-000000000900")!, revision: 1,
        action: .filter(.deny), priority: .normal, process: .anyProcess, destination: .anyEndpoint,
        transportProtocol: .anySupportedProtocol, port: nil, direction: .outgoing, owner: .authorizedUser,
        notes: note, createdAt: listNow, modifiedAt: listNow
    )
}

@Test func aLineStopsOfferingUndoOnceAChangeWithNoLineIsSaved() throws {
    let slack = try rule("Blocked on the Map"), mail = try rule("Added on the Rules page")
    var log = RuleChangeLog()
    #expect(!log.isNewest(log.finished))
    log.record(before: [], after: [slack], generation: 5, isRedo: false)
    log.finish(5)
    let line = log.finished
    #expect(log.isNewest(line))
    // The Rules page adds a rule and posts no line, so the first line is still
    // on screen. Its Undo would remove the new rule.
    log.record(before: [slack], after: [slack, mail], generation: 6, isRedo: false)
    log.finish(6)
    #expect(log.plan?.affectedRuleIDs == [mail.id])
    #expect(!log.isNewest(line))
}

@Test func aSlowChangeDoesntOfferToUndoANewerOne() throws {
    let slack = try rule("Slow"), mail = try rule("Newer")
    var log = RuleChangeLog()
    log.record(before: [], after: [slack], generation: 5, isRedo: false)
    // Saved while the filter is still applying the first one.
    log.record(before: [slack], after: [slack, mail], generation: 6, isRedo: false)
    log.finish(5)
    #expect(!log.isNewest(log.finished))
    log.finish(6)
    #expect(log.isNewest(log.finished))
}

@Test func undoingAChangeOffersRedoUntilAnotherChange() throws {
    let slack = try rule("Undone"), mail = try rule("Newer")
    var log = RuleChangeLog()
    log.record(before: [], after: [slack], generation: 5, isRedo: false)
    log.finish(5)
    let blocked = log.finished
    log.record(before: [slack], after: [], generation: 6, isRedo: true)
    log.finish(6)
    let undone = log.finished
    #expect(log.isRedo)
    #expect(log.isNewest(undone))
    #expect(!log.isNewest(blocked))
    log.record(before: [], after: [mail], generation: 7, isRedo: false)
    log.finish(7)
    #expect(!log.isRedo)
    #expect(!log.isNewest(undone))
}

@Test func aChangeThatChangedNothingHasNoUndo() throws {
    let slack = try rule("Same")
    var log = RuleChangeLog()
    log.record(before: [slack], after: [slack], generation: 5, isRedo: true)
    #expect(log.plan == nil)
    #expect(!log.isRedo)
}
