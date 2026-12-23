import Foundation
import RiftCore
import Testing
@testable import RiftControl

@Test func severalSelectedRowsStaySelectedAfterARefresh() throws {
    let rows = [try listRow("one", "a.test"), try listRow("two", "b.test"), try listRow("three", "c.test")]
    let nodes = listNodes(rows)
    let selection = Set(nodes.prefix(2).map(\.id))
    #expect(MonitorSelectionResolver.resolve(selection: selection, eventID: nil, in: listNodes(rows.reversed())) == selection)
}

@Test func aRowThatLeavesTheListLeavesTheSelection() throws {
    let rows = [try listRow("one", "a.test"), try listRow("two", "b.test")]
    let selection = Set(listNodes(rows).map(\.id))
    let left = listNodes([rows[0]])
    #expect(MonitorSelectionResolver.resolve(selection: selection, eventID: rows[1].id, in: left) == Set(left.map(\.id)))
}

@Test func oneSelectedConnectionIsStillFoundWhenItsGroupIsGone() throws {
    let row = try listRow("one", "a.test")
    let nodes = listNodes([row], lens: .country)
    let resolved = MonitorSelectionResolver.resolve(selection: ["gone"], eventID: row.id, in: nodes)
    #expect(resolved == [try #require(MonitorHierarchyBuilder.node(forEventID: row.id, in: nodes)).id])
    #expect(MonitorSelectionResolver.resolve(selection: [], eventID: row.id, in: nodes).isEmpty)
}

@Test func selectedRowsComeInListOrderAtEveryLevel() throws {
    let rows = [try listRow("one", "a.test"), try listRow("one", "b.test", age: 1), try listRow("two", "c.test", age: 2)]
    let nodes = listNodes(rows)
    let server = try #require(nodes[0].children?.last)
    let ids: Set = [nodes[1].id, server.id, "gone"]
    #expect(MonitorSelectionResolver.nodes(withIDs: ids, in: nodes).map(\.id) == [server.id, nodes[1].id])
}

@Test func aServerInsideASelectedAppIsntDecidedTwice() throws {
    let rows = [try listRow("one", "a.test"), try listRow("one", "b.test"), try listRow("two", "c.test")]
    let nodes = listNodes(rows)
    let one = try #require(nodes.first { $0.eventIDs.count == 2 })
    let everything = [one] + (one.children ?? []) + nodes.filter { $0.id != one.id }
    #expect(MonitorSelectionResolver.withoutNested(everything) { _ in true }.map(\.id) == [one.id] + nodes.filter { $0.id != one.id }.map(\.id))
}

// MARK: Holding the list still

@Test func rowsThatLeaveKeepTheirPlaceWhileTheListHoldsStill() throws {
    let rows = [try listRow("one", "a.test"), try listRow("two", "b.test"), try listRow("three", "c.test")]
    let previous = listNodes(rows)
    let updated = listNodes([rows[2], try listRow("four", "d.test"), rows[0]])
    let held = MonitorHierarchyOrder.keepingPositions(of: previous, in: updated, retainsMissing: true)
    #expect(held.prefix(3).map(\.id) == previous.map(\.id))
    #expect(held.count == 4)
    let present = updated.reduce(into: Set<String>()) { $0.formUnion($1.eventIDs) }
    #expect(MonitorHierarchyOrder.retainedEventIDs(in: held, missingFrom: present) == [rows[1].id])
    #expect(MonitorHierarchyOrder.keepingPositions(of: previous, in: updated).count == 3)
}

@Test func aHeldRowStillShowsItsNewNumbers() throws {
    let first = try listRow("one", "a.test", received: 10)
    let other = try listRow("two", "b.test")
    let updated = listNodes([other, first, try listRow("one", "a.test", received: 5)])
    let held = MonitorHierarchyOrder.keepingPositions(of: listNodes([first, other]), in: updated, retainsMissing: true)
    let row = try #require(held.first { $0.eventIDs.contains(first.id) })
    #expect(row.aggregate.bytesInbound == 15)
    #expect(row.children?.first?.aggregate.flowCount == 2)
}

@Test func theListHoldsStillWhileItIsInUse() {
    var hold = MonitorListHold()
    #expect(!hold.isActive(at: listNow))
    for reason in [\MonitorListHold.menuIsOpen, \.dialogIsOpen, \.isScrolling] {
        hold[keyPath: reason] = true
        #expect(hold.isActive(at: listNow))
        hold[keyPath: reason] = false
        #expect(!hold.isActive(at: listNow))
    }
    hold.usedKeyboard(at: listNow)
    #expect(hold.isActive(at: listNow.addingTimeInterval(MonitorListHold.keyboardPause - 0.1)))
    #expect(!hold.isActive(at: listNow.addingTimeInterval(MonitorListHold.keyboardPause)))
}

@Test func aPointerThatOnlyRestsOnTheListLetsGo() {
    var hold = MonitorListHold()
    hold.movedPointer(at: listNow)
    #expect(hold.isActive(at: listNow.addingTimeInterval(MonitorListHold.pointerPause - 0.1)))
    #expect(!hold.isActive(at: listNow.addingTimeInterval(MonitorListHold.pointerPause)))
    // Moving it again holds the list for as long again.
    let later = listNow.addingTimeInterval(3)
    hold.movedPointer(at: later)
    #expect(hold.release(after: later) == later.addingTimeInterval(MonitorListHold.pointerPause))
    hold.pointerLeft()
    #expect(!hold.isActive(at: later))
}

@Test func leavingTheWindowLetsGoUnlessAMenuOrDialogIsOpen() {
    var hold = MonitorListHold()
    hold.movedPointer(at: listNow)
    hold.usedKeyboard(at: listNow)
    hold.isScrolling = true
    hold.leftWindow()
    #expect(!hold.isActive(at: listNow))
    for reason in [\MonitorListHold.menuIsOpen, \.dialogIsOpen] {
        hold[keyPath: reason] = true
        hold.leftWindow()
        #expect(hold.isActive(at: listNow.addingTimeInterval(3_600)))
        hold[keyPath: reason] = false
    }
}

// MARK: Sorting

@Test func headersSortBothWaysIncludingInsideGroups() throws {
    let rows = [
        try listRow("beta", "small.test", age: 1, received: 10),
        try listRow("beta", "large.test", age: 2, received: 500),
        try listRow("alpha", "a.test", age: 3, received: 90),
    ]
    let nodes = listNodes(rows)
    let received = MonitorHierarchySort(.received).sorted(nodes)
    #expect(received.map(\.title) == ["beta", "alpha"].map { DisplaySanitizer.plainText($0) })
    #expect(received[0].children?.first?.aggregate.bytesInbound == 500)
    let reversed = MonitorHierarchySort(.received, ascending: true).sorted(nodes)
    #expect(reversed.map(\.id) == received.reversed().map(\.id))
    #expect(reversed[1].children?.first?.aggregate.bytesInbound == 10)
    #expect(MonitorHierarchySort(.name).sorted(nodes).first?.title == DisplaySanitizer.plainText("alpha"))
    #expect(MonitorHierarchySort.mostRecent.sorted(nodes).first?.title == DisplaySanitizer.plainText("beta"))
}

@Test func theDecisionColumnPutsBlockedFirst() throws {
    let rows = [
        try listRow("allowed", "a.test"),
        try listRow("undecided", "b.test", reason: .unmatchedModeFallback),
        try listRow("blocked", "c.test", action: .deny),
        try listRow("mixed", "d.test"), try listRow("mixed", "e.test", action: .deny),
    ]
    let words = MonitorHierarchySort(.decision).sorted(listNodes(rows)).map(\.decisionWord)
    #expect(words == [.blocked, .someBlocked, .noRule, .allowed])
}

@Test func rowsSeenAtTheSameMomentNeverSwap() throws {
    let rows = try ["a.test", "b.test", "c.test", "d.test"].map { try listRow("one", $0) }
    let first = MonitorHierarchySort.mostRecent.sorted(listNodes(rows))
    for _ in 0..<20 {
        let again = MonitorHierarchySort.mostRecent.sorted(listNodes(rows.shuffled()))
        #expect(again.first?.children?.map(\.id) == first.first?.children?.map(\.id))
    }
}

// MARK: Words, countries and first seen

@Test func anAddedRuleSaysWhatHappensFromNowOn() throws {
    let allowed = try listRow("one", "a.test")
    let blocked = try listRow("two", "b.test", action: .deny)
    let nodes = listNodes([allowed, blocked], coverages: [
        allowed.id: MonitorRuleCoverage(state: .exact, currentAction: .deny),
        blocked.id: MonitorRuleCoverage(state: .exact, currentAction: .allow),
    ])
    #expect(Set(nodes.map(\.decisionWord.title)) == ["Now blocked", "Now allowed"])
    #expect(Set(nodes.compactMap(\.ruleWord)) == ["Block", "Allow"])
    #expect(MonitorDecisionWord.allCases.filter(\.isBlocked) == [.someBlocked, .nowBlocked, .blocked])
    let node = try #require(nodes.first { $0.eventIDs == [allowed.id] })
    #expect(MonitorDecisionSentence.text(rows: [allowed], aggregate: node.aggregate, coverage: node.ruleCoverage)
        == "You allowed it when Rift asked. A rule blocks it from now on.")
}

@Test func aRuleForAPartlyBlockedAppSaysWhatHappensFromNowOn() throws {
    let rows = [try listRow("one", "a.test"), try listRow("one", "b.test", action: .deny)]
    let aggregate = MonitorAggregate(rows: rows)
    func word(_ action: FilterAction?) -> MonitorDecisionWord {
        MonitorDecisionWord(aggregate: aggregate, coverage: MonitorRuleCoverage(state: .exact, currentAction: action))
    }
    #expect(word(.deny) == .nowBlocked)
    #expect(word(.allow) == .nowAllowed)
    #expect(word(nil) == .someBlocked)
    let coverage = MonitorRuleCoverage(state: .exact, currentAction: .deny)
    #expect(MonitorDecisionSentence.text(rows: rows, aggregate: aggregate, coverage: coverage)
        == "1 of 2 connections were blocked. A rule blocks them from now on.")
}

@Test func theInspectorSentenceCoversOneOrMany() throws {
    let rows = [try listRow("one", "a.test"), try listRow("one", "b.test", action: .deny)]
    let none = MonitorRuleCoverage(state: .noRule)
    #expect(MonitorDecisionSentence.text(rows: rows, aggregate: MonitorAggregate(rows: rows), coverage: none)
        == "1 of 2 connections were blocked.")
    #expect(MonitorDecisionSentence.text(rows: [rows[0]], aggregate: MonitorAggregate(rows: [rows[0]]), coverage: none)
        == "You allowed it when Rift asked.")
}

@Test func anAppInSeveralCountriesSaysHowMany() throws {
    let context = MonitorSearchContext(
        countryCode: { ["203.0.113.10": "JP", "198.51.100.8": "DE"][$0.description] },
        countryName: { ["JP": "Japan", "DE": "Germany"][$0] }
    )
    let japan = try listRow("one", "a.test")
    let germany = try listRow("one", "b.test", address: "198.51.100.8", age: 1)
    let unknown = try listRow("two", "c.test", address: "192.0.2.1", age: 2)
    let nodes = MonitorHierarchySort.mostRecent.sorted(listNodes([japan, germany, unknown], context: context))
    #expect(nodes.map(\.country) == ["2 countries", nil])
    #expect(nodes[0].children?.map(\.country) == ["Japan", "Germany"])
    #expect(listNodes([japan], context: context).first?.country == "Japan")
}

@Test func firstSeenComesFromHistoryAndFiltersNewServers() throws {
    let earlier = try listRow("one", "old.test", age: 3 * 86_400)
    let again = try listRow("one", "old.test", age: 5)
    let new = try listRow("one", "new.test", age: 5)
    var context = MonitorSearchContext()
    context.firstSeen = MonitorFirstSeen(rows: [earlier, again, new])
    var state = MonitorQueryState(time: .tenMinutes)
    state.showOnlyNewToday(true)
    #expect(state.time == .day)
    #expect(state.apply(to: [again, new], now: listNow, context: context).map(\.id) == [new.id])
    let nodes = listNodes([again], context: context)
    #expect(nodes.first?.firstSeen == earlier.event.occurredAt)
    #expect(listNodes([again]).first?.firstSeen == again.event.occurredAt)
}

@Test func theUngroupedListHasOneRowPerConnection() throws {
    let rows = [try listRow("one", "a.test"), try listRow("one", "a.test", age: 4), try listRow("two", nil, age: 9)]
    let nodes = listNodes(rows, lens: .ungrouped)
    #expect(nodes.map(\.eventID) == rows.map(\.id))
    #expect(nodes.allSatisfy { $0.children == nil && $0.kind == .flow })
    #expect(nodes.map(\.title) == ["a.test", "a.test", "203.0.113.10"].map { DisplaySanitizer.plainText($0) })
    #expect(nodes.map(\.appLabel) == ["one", "one", "two"].map { DisplaySanitizer.plainText($0) })
}
