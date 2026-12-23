import RiftControl
import RiftCore
import Foundation
import Testing

private func rule(_ priority: RulePriority = .normal) throws -> Rule {
    try Rule(
        id: UUID(), lineageID: UUID(), revision: 1, action: .filter(.allow), priority: priority,
        process: .exact(.developerID(SignedCodeIdentity(teamIdentifier: "TEAM", signingIdentifier: "com.example.app"))),
        destination: .normalizedExactHostnameSet([DomainName("slack.com")]),
        transportProtocol: .anySupportedProtocol, port: nil, direction: .outgoing, owner: .authorizedUser,
        createdAt: Date(), modifiedAt: Date()
    )
}

private func edit(
    _ fields: RuleBulkEditFields, _ rules: [Rule]? = nil, lists: Bool = true
) throws -> RuleBulkEdit {
    try fields.edit(for: rules ?? [rule()], filterSupportsExtendedRules: lists)
}

private let longNote = String(repeating: "a", count: PolicyLimits.maximumNotesScalars + 1)

@Test func nothingPickedChangesNothing() throws {
    #expect(try edit(RuleBulkEditFields()).isEmpty)
}

@Test func onlyWhatIsPickedChanges() throws {
    var fields = RuleBulkEditFields()
    fields.action = .block
    fields.port = .these
    fields.ports = " 80, 443 "
    #expect(try edit(fields) == RuleBulkEdit(action: .filter(.deny), port: .range(.parse("80, 443"))))
    fields = RuleBulkEditFields()
    fields.port = .any
    fields.transport = .udp
    fields.note = .replace
    fields.newNote = " For work\n"
    #expect(try edit(fields) == RuleBulkEdit(transport: .udp, port: .any, note: "For work"))
    // Replacing a note with nothing removes it.
    fields = RuleBulkEditFields()
    fields.note = .replace
    #expect(try edit(fields) == RuleBulkEdit(note: ""))
}

@Test func whatWasTypedBeforeNoChangeDoesNotCount() throws {
    var fields = RuleBulkEditFields()
    fields.action = .block
    fields.note = .replace
    fields.newNote = longNote
    #expect(throws: RuleEditorProblem.noteTooLong) { try edit(fields) }
    fields.note = .unchanged
    #expect(try edit(fields) == RuleBulkEdit(action: .filter(.deny)))

    fields.port = .these
    fields.ports = "0"
    #expect(throws: RuleEditorProblem.invalidPort) { try edit(fields) }
    fields.port = .unchanged
    #expect(try edit(fields) == RuleBulkEdit(action: .filter(.deny)))
}

@Test func aBulkEditKeepsTheRulesOfOneEdit() throws {
    var fields = RuleBulkEditFields()
    fields.port = .these
    #expect(throws: RuleEditorProblem.invalidPort) { try edit(fields) }
    fields.ports = "80, 443"
    #expect(throws: RuleEditorProblem.portListNeedsFilter) { try edit(fields, lists: false) }
    fields = RuleBulkEditFields()
    fields.action = .ask
    let exception = try rule(.elevatedUser)
    #expect(throws: RuleEditorProblem.exceptionOnlyAllows) { try edit(fields, [rule(), exception]) }
    fields.action = .allow
    #expect(try edit(fields, [rule(), exception]) == RuleBulkEdit(action: .filter(.allow)))
}
