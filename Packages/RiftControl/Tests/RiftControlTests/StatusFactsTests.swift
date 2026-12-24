import Foundation
import RiftCore
import Testing
@testable import RiftControl

private func filter(_ lifecycle: LifecycleState?, buildCanFilter: Bool = true) -> FilterStatus {
    ProtectionStatus.resolve(ProtectionInputs(buildCanFilter: buildCanFilter, lifecycle: lifecycle)).filter
}

@Test func theFilterRowSaysOnOnlyWhenMacOSDoes() {
    #expect(filter(.enabled) == .on)
    #expect(FilterStatus.on.title == "On")
    for state: LifecycleState? in [
        nil, .notInstalled, .activating, .awaitingApproval, .active, .savingFilterConfiguration, .denied(message: ""),
        .disabled, .stale, .replacing, .failed(message: ""), .uninstalling,
    ] {
        #expect(filter(state) != .on)
    }
    #expect(filter(.enabled, buildCanFilter: false) == .unavailable)
    #expect(filter(.disabled) == .off)
    #expect(filter(.notInstalled) == .notInstalled)
    #expect(filter(.awaitingApproval) == .needsApproval)
    #expect(filter(.failed(message: "")) == .unknown)
}

@Test func anOldConnectionDoesntLookLikeAStoppedFilterWhileNothingIsRecorded() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let english = Locale(identifier: "en")
    #expect(LastConnectionSeen.text(at: now - 7_200, now: now, isRecording: false) == "Not recorded while history is off")
    #expect(LastConnectionSeen.text(at: now - 4, now: now, isRecording: true, locale: english) == "4 seconds ago")
    #expect(LastConnectionSeen.text(at: now, now: now, isRecording: true) == "Just now")
    // A clock that moved back never reads as a connection in the future.
    #expect(LastConnectionSeen.text(at: now + 60, now: now, isRecording: true) == "Just now")
    #expect(LastConnectionSeen.text(at: nil, now: now, isRecording: true) == "None yet")
}
