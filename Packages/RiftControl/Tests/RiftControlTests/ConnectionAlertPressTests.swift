import Foundation
import Testing
@testable import RiftControl

private let shown = Date(timeIntervalSince1970: 1_000)

/// Clicks the same spot at each time, in seconds after the alert appeared, and
/// says which clicks answer it. Clicks before 0 land on the alert before.
private func accepted(clicksAt times: [TimeInterval], doubleClickInterval: TimeInterval = 0.5) -> [Bool] {
    var run = ConnectionAlertClickRun()
    var count = 0
    var last: TimeInterval?
    return times.compactMap { time in
        count = last.map { time - $0 <= doubleClickInterval } == true ? count + 1 : 1
        last = time
        guard time >= 0 else { return nil }
        let date = shown.addingTimeInterval(time)
        run.mouseDown(count: count, at: date)
        return ConnectionAlertPress(clickedAt: date, runBegan: run.began, now: date)
            .isAccepted(at: date, presentedAt: shown, doubleClickInterval: doubleClickInterval)
    }
}

@Test func aDoubleClickAcrossTwoAlertsAnswersOnlyTheFirst() {
    #expect(accepted(clicksAt: [-0.1, 0.1]) == [false])
    #expect(accepted(clicksAt: [-0.1, 0.6], doubleClickInterval: 1) == [false])
    // The slowest double-click System Settings allows.
    #expect(accepted(clicksAt: [-0.1, 4.8], doubleClickInterval: 5) == [false])
    // More clicks in the same run.
    #expect(accepted(clicksAt: [-0.1, 0.2, 0.5, 0.8]) == [false, false, false])
}

@Test func fourSlowClicksOnOneAlertCountWithASlowDoubleClick() {
    #expect(accepted(clicksAt: [0.2, 2.2, 4.2, 6.2], doubleClickInterval: 5) == [false, true, true, true])
    #expect(accepted(clicksAt: [2, 4, 6, 8], doubleClickInterval: 5) == [true, true, true, true])
}

@Test func fastClicksOnOneAlertCountOnceTheDelayIsOver() {
    #expect(accepted(clicksAt: [0.1, 0.25, 0.4, 0.55, 0.7]) == [false, false, false, true, true])
    #expect(accepted(clicksAt: [3, 3.1, 3.2]) == [true, true, true])
}

@Test func theClickDelayIsFixedAndShort() {
    #expect(ConnectionAlertPress.clickDelay <= 1)
    for interval in [0.2, 0.5, 5] {
        #expect(accepted(clicksAt: [0.4], doubleClickInterval: interval) == [false])
        #expect(accepted(clicksAt: [0.5], doubleClickInterval: interval) == [true])
    }
}

@Test func clicksThatBeganOnTheAlertBeforeStillBlockInTime() {
    let times = [-0.5] + stride(from: 1.5, through: 13.5, by: 2)
    #expect(accepted(clicksAt: times, doubleClickInterval: 5) == [false, false, true, true, true, true, true])
}

@Test func answeringSeveralAlertsAtASteadyPaceWorksWithASlowDoubleClick() {
    #expect(accepted(clicksAt: [-0.2, 1, 2.2], doubleClickInterval: 1.7) == [false, true])
}

@Test func keysAndVoiceOverPressButtonsAfterASecond() {
    func accepts(after seconds: TimeInterval) -> Bool {
        ConnectionAlertPress.other.isAccepted(at: shown.addingTimeInterval(seconds), presentedAt: shown, doubleClickInterval: 0.5)
    }
    #expect(!accepts(after: 0.9))
    #expect(accepts(after: 1))
}

@Test func anOldClickIsNotWhatPressedTheButton() {
    func press(_ age: TimeInterval) -> ConnectionAlertPress {
        ConnectionAlertPress(clickedAt: shown, runBegan: nil, now: shown.addingTimeInterval(age))
    }
    #expect(press(0.01) == .click(shown, runBegan: nil))
    #expect(press(5) == .other)
    #expect(ConnectionAlertPress(clickedAt: nil, runBegan: shown, now: shown) == .other)
}

// MARK: Heights

@Test func detailsAndTheDeveloperTextAreWholeWhenThereIsRoom() {
    let heights = ConnectionAlertHeights(room: 500, details: 360, developerText: 104)
    #expect(heights.details == 360)
    #expect(heights.developerText == 104)
}

@Test func detailsGetTheHeightThatIsLeft() {
    let some = ConnectionAlertHeights(room: 330, details: 360, developerText: 104)
    #expect(some.developerText == 104)
    #expect(some.details == 226)
    let little = ConnectionAlertHeights(room: 230, details: 360, developerText: 104)
    #expect(little.developerText == ConnectionAlertHeights.minimumDeveloperText)
    #expect(little.details == 174)
    #expect(ConnectionAlertHeights(room: 230, details: 360, developerText: 0).details == 230)
}

@Test func theDeveloperTextKeepsThreeLines() {
    for room in stride(from: 0.0, through: 600, by: 10) {
        let heights = ConnectionAlertHeights(room: room, details: 360, developerText: 104)
        #expect(heights.developerText >= 48)
        #expect(heights.details >= ConnectionAlertHeights.minimumDetails)
        // Taller than the room only when neither can give up more.
        let minimum = ConnectionAlertHeights.minimumDetails + ConnectionAlertHeights.minimumDeveloperText
        #expect(heights.details + heights.developerText <= max(room, minimum))
    }
    // Short text, and Details that are closed, never get more than they need.
    let short = ConnectionAlertHeights(room: 300, details: 0, developerText: 32)
    #expect(short.developerText == 32)
    #expect(short.details == 0)
}

@Test func aHeldKeyNeverAnswers() {
    let later = shown.addingTimeInterval(5)
    let press = ConnectionAlertPress(clickedAt: nil, runBegan: nil, keyRepeatedAt: later, now: later)
    #expect(press == .heldKey)
    #expect(!press.isAccepted(at: later, presentedAt: shown, doubleClickInterval: 0.5))
    // VoiceOver can press a button long after a key was held.
    #expect(ConnectionAlertPress(clickedAt: nil, runBegan: nil, keyRepeatedAt: shown, now: later) == .other)
}
