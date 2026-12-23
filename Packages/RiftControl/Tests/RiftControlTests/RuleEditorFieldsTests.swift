import Foundation
import RiftControl
import RiftCore
import Testing

/// The real list ships in the app, so these tests bring a small one.
private let suffixes = PublicSuffixList("com\nuk\nco.uk\n")
private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func app() throws -> ProcessCondition {
    .exact(.developerID(try SignedCodeIdentity(teamIdentifier: "TEAM", signingIdentifier: "slack")))
}

private func draft(
    _ fields: RuleEditorFields,
    editing rule: Rule? = nil,
    permitsSystem: Bool = false,
    supportsExtended: Bool = true
) throws(RuleEditorProblem) -> ManualRuleDraft {
    let process = (try? app()) ?? .anyProcess
    return try fields.draft(
        editing: rule,
        apps: [
            RuleIdentityChoice(process: .anyProcess, permitsSystemOwner: false),
            RuleIdentityChoice(process: process, permitsSystemOwner: permitsSystem),
        ],
        filterSupportsExtendedRules: supportsExtended,
        suffixes: suffixes,
        now: now
    )
}

private func fields(_ servers: String = "slack.com", _ change: (inout RuleEditorFields) throws -> Void = { _ in }) throws -> RuleEditorFields {
    var value = RuleEditorFields(now: now)
    value.process = try app()
    value.servers = servers
    try change(&value)
    return value
}

private func rule(
    action: RuleAction = .filter(.allow),
    priority: RulePriority = .normal,
    destination: DestinationCondition? = nil,
    transport: ProtocolCondition = .anySupportedProtocol,
    port: PortRange? = nil,
    owner: OwnerCondition = .authorizedUser,
    profileID: UUID? = nil,
    groupID: UUID? = nil,
    expiresAt: Date? = nil,
    isEnabled: Bool = true,
    reviewState: RuleReviewState = .reviewed,
    note: String = ""
) throws -> Rule {
    try Rule(
        id: UUID(), lineageID: UUID(), revision: 1, action: action, priority: priority, process: app(),
        destination: destination ?? .normalizedExactHostnameSet([DomainName("slack.com")]),
        transportProtocol: transport, port: port, direction: .outgoing, owner: owner, profileID: profileID,
        localGroupID: groupID, expiresAt: expiresAt, isEnabled: isEnabled, reviewState: reviewState,
        notes: note, createdAt: now, modifiedAt: now
    )
}

@Test func advancedOpensOnlyForARuleThatUsesIt() throws {
    #expect(!RuleEditorFields(now: now).usesAdvanced)
    #expect(!RuleEditorFields(rule: try rule()).usesAdvanced)
    // The fields outside Advanced don't open it.
    #expect(!RuleEditorFields(rule: try rule(
        action: .privacy(.hide), destination: .endpointClass(.bonjour), expiresAt: now
    )).usesAdvanced)
    let advanced = [
        try rule(port: PortRange(443, 443)),
        try rule(transport: .tcp),
        try rule(profileID: UUID()),
        try rule(groupID: UUID()),
        try rule(priority: .high),
        try rule(priority: .elevatedUser),
        try rule(owner: .system),
        try rule(isEnabled: false),
        try rule(reviewState: .unreviewed),
        try rule(note: "For work"),
    ]
    for rule in advanced { #expect(RuleEditorFields(rule: rule).usesAdvanced) }
}

@Test func editingARuleKeepsEverythingInIt() throws {
    let profile = UUID()
    let group = UUID()
    let original = try rule(
        priority: .high, destination: .normalizedDomainSet([DomainName("slack.com"), DomainName("example.com")]),
        transport: .udp, port: .parse("80, 443"), owner: .specificUser(uid: 502), profileID: profile,
        groupID: group, expiresAt: now.addingTimeInterval(60), isEnabled: false,
        reviewState: .unreviewed, note: "For work"
    )
    let result = try draft(RuleEditorFields(rule: original), editing: original)
    #expect(result == ManualRuleDraft(
        action: original.action, priority: .high, process: original.process, destination: original.destination,
        transport: .udp, port: original.port, direction: .outgoing, owner: .specificUser(uid: 502),
        profileID: profile, localGroupID: group, expiresAt: original.expiresAt, isEnabled: false,
        reviewState: .unreviewed, note: "For work"
    ))
}

@Test func everyKindOfServerMakesItsOwnRule() throws {
    func destination(_ kind: RuleEditorFields.ServerKind, _ text: String = "") throws -> DestinationCondition {
        try draft(try fields(text) { $0.serverKind = kind }).destination
    }
    #expect(try destination(.servers, "slack.com, a.slack.com")
        == .normalizedExactHostnameSet([DomainName("slack.com"), DomainName("a.slack.com")]))
    #expect(try destination(.servers, "198.51.100.7")
        == .normalizedIPSet([IPInterval(exact: IPAddress("198.51.100.7"))]))
    #expect(try destination(.domains, "slack.com") == .normalizedDomainSet([DomainName("slack.com")]))
    #expect(try destination(.any) == .anyEndpoint)
    #expect(try destination(.localNetwork) == .endpointClass(.localNetwork))
    #expect(try destination(.bonjour) == .endpointClass(.bonjour))
    #expect(try destination(.multicast) == .endpointClass(.multicast))
    #expect(try destination(.broadcast) == .endpointClass(.broadcast))
}

@Test func durationsSetWhenTheRuleEnds() throws {
    #expect(try draft(try fields()).expiresAt == nil)
    #expect(try draft(try fields { $0.duration = .lasting(.oneHour) }).expiresAt == now.addingTimeInterval(3_600))
    let end = now.addingTimeInterval(90)
    #expect(try draft(try fields { $0.duration = .until; $0.expiry = end }).expiresAt == end)
}

@Test func problemsNameTheServerThatIsWrong() throws {
    #expect(throws: RuleEditorProblem.noServer) { try draft(try fields(" , ")) }
    #expect(throws: RuleEditorProblem.invalidServer("not a name")) { try draft(try fields("slack.com, not a name")) }
    #expect(throws: RuleEditorProblem.mixedServers) { try draft(try fields("slack.com, 198.51.100.7")) }
    #expect(throws: RuleEditorProblem.someSubdomains) { try draft(try fields("*.slack.com, example.com")) }
    #expect(throws: RuleEditorProblem.wholeRegistry("co.uk")) {
        try draft(try fields("co.uk") { $0.serverKind = .domains })
    }
    #expect(throws: RuleEditorProblem.subdomainsNeedNames) {
        try draft(try fields("198.51.100.7") { $0.serverKind = .domains })
    }
    let many = (0...PolicyLimits.maximumDestinationMembers).map { "s\($0).test" }.joined(separator: ",")
    #expect(throws: RuleEditorProblem.tooManyServers) { try draft(try fields(many)) }
}

@Test func otherFieldsAreCheckedToo() throws {
    #expect(throws: RuleEditorProblem.incomingNames) { try draft(try fields { $0.direction = .incoming }) }
    #expect(throws: RuleEditorProblem.incomingNames) { try draft(try fields { $0.direction = .bidirectional }) }
    #expect(throws: RuleEditorProblem.expired) { try draft(try fields { $0.duration = .until; $0.expiry = now }) }
    #expect(throws: RuleEditorProblem.invalidPort) { try draft(try fields { $0.ports = "https" }) }
    let ports = (1...17).map { String($0 * 10) }.joined(separator: ",")
    #expect(throws: RuleEditorProblem.tooManyPorts) { try draft(try fields { $0.ports = ports }) }
    #expect(throws: RuleEditorProblem.noteTooLong) {
        try draft(try fields { $0.note = String(repeating: "a", count: PolicyLimits.maximumNotesScalars + 1) })
    }
    #expect(throws: RuleEditorProblem.unavailableApp) {
        try draft(try fields { $0.process = .exact(.unsigned(
            normalizedPath: "/tmp/tool", fileHash: try CodeDigest(hex: String(repeating: "ab", count: 32), expectedByteCount: 32)
        )) })
    }
}

@Test func onlySomeAppsMayHaveSystemRules() throws {
    let system = try fields { $0.owner = .system }
    #expect(throws: RuleEditorProblem.systemAccount) { try draft(system) }
    #expect(try draft(system, permitsSystem: true).owner == .system)
    #expect(throws: RuleEditorProblem.systemAccount) {
        try draft(try fields { $0.owner = .system; $0.process = .anyProcess }, permitsSystem: true)
    }
}

@Test func newRulesWaitForAFilterThatKnowsThem() throws {
    let list = try fields { $0.ports = "80, 443" }
    #expect(throws: RuleEditorProblem.portListNeedsFilter) { try draft(list, supportsExtended: false) }
    let high = try fields { $0.priority = .high }
    #expect(throws: RuleEditorProblem.highPriorityNeedsFilter) { try draft(high, supportsExtended: false) }
    // A rule that already has them keeps them.
    let existing = try rule(priority: .high, port: .parse("80, 443"))
    #expect(try draft(RuleEditorFields(rule: existing), editing: existing, supportsExtended: false).priority == .high)
}

@Test func goingAboveBlocklistsNeedsAnAppAndExactServers() throws {
    func exception(_ change: (inout RuleEditorFields) -> Void = { _ in }) throws -> RuleEditorFields {
        try fields { $0.action = .allow; $0.priority = .aboveBlocklists; change(&$0) }
    }
    #expect(try draft(try exception()).priority == .elevatedUser)
    #expect(throws: RuleEditorProblem.exceptionNeedsApp) { try draft(try exception { $0.process = .anyProcess }) }
    #expect(throws: RuleEditorProblem.exceptionNeedsServers) { try draft(try exception { $0.serverKind = .domains }) }
    #expect(throws: RuleEditorProblem.exceptionNeedsServers) { try draft(try exception { $0.serverKind = .any }) }
    // Only a rule that allows can go above a blocklist.
    #expect(try draft(try exception { $0.action = .block }).priority == .normal)
}

@Test func problemsSayWhichFieldTheyBelongTo() {
    #expect(RuleEditorProblem.wholeRegistry("co.uk").field == .server)
    #expect(RuleEditorProblem.expired.field == .duration)
    #expect(!RuleEditorProblem.expired.field.isAdvanced)
    #expect(RuleEditorProblem.exceptionNeedsApp.field == .priority)
    #expect(RuleEditorProblem.exceptionNeedsApp.field.isAdvanced)
}
