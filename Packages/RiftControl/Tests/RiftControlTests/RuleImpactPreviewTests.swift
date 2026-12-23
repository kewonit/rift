import RiftControl
import RiftCore
import RiftIPC
import Foundation
import Testing

private let client = "preview.client"
private let activeProfile = UUID()

@Test func aRuleNothingContradictsHasNoConflict() throws {
    #expect(try conflict(.filter(.deny), hosts("a.test"), rules: []) == nil)
    // A broader rule with the other action loses to the more specific one.
    let broad = try previewRule(.filter(.deny), .anyEndpoint, process: .anyProcess)
    #expect(try conflict(.filter(.allow), hosts("a.test"), rules: [broad]) == nil)
}

@Test func aRuleThatAlreadyDoesThisIsFound() throws {
    let existing = try previewRule(.filter(.deny), domains("a.test"))
    #expect(try conflict(.filter(.deny), hosts("www.a.test"), rules: [existing]) == .duplicate(of: existing))
    // While it's off it does nothing, so it isn't a duplicate.
    let off = try previewRule(.filter(.deny), domains("a.test"), isEnabled: false)
    #expect(try conflict(.filter(.deny), hosts("www.a.test"), rules: [off]) == nil)
}

@Test func aRuleWinsOnlyWhenItCoversEverything() throws {
    let high = try previewRule(.filter(.deny), .anyEndpoint, priority: .high)
    #expect(try conflict(.filter(.allow), hosts("a.test"), rules: [high]) == .overridden(by: high))
    #expect(try conflict(.filter(.allow), hosts("a.test", "b.test"), rules: [high]) == .overridden(by: high))
    #expect(try conflict(.filter(.allow), .anyEndpoint, rules: [high]) == .overridden(by: high))
    // At the same priority, Block beats Allow for the same server.
    let same = try previewRule(.filter(.deny), domains("a.test"))
    #expect(try conflict(.filter(.allow), domains("a.test"), rules: [same]) == .overridden(by: same))
    let range = try previewRule(.filter(.deny), addresses("10.0.0.0/8"), priority: .high)
    #expect(try conflict(.filter(.allow), addresses("10.0.0.0/24"), rules: [range]) == .overridden(by: range))
}

@Test func anExceptionInsideADomainIsNamed() throws {
    // Every subdomain of slack.com is still blocked.
    let exception = try previewRule(.filter(.allow), hosts("slack.com"))
    #expect(try conflict(.filter(.deny), domains("slack.com"), rules: [exception])
        == .partlyOverridden(by: exception, server: "slack.com"))
    let subdomain = try previewRule(.filter(.allow), domains("files.slack.com"))
    #expect(try conflict(.filter(.deny), domains("slack.com"), rules: [subdomain]) == nil)
}

@Test func anExceptionInsideARangeIsNamed() throws {
    let exception = try previewRule(.filter(.allow), addresses("10.0.0.0/24"))
    #expect(try conflict(.filter(.deny), addresses("10.0.0.0/8"), rules: [exception])
        == .partlyOverridden(by: exception, server: "10.0.0.0-10.0.0.255"))
}

@Test func oneRecentConnectionDoesNotStandForEveryServer() throws {
    let exception = try previewRule(.filter(.allow), hosts("a.test"))
    #expect(try conflict(.filter(.deny), .anyEndpoint, rules: [exception], recent: ["a.test"])
        == .partlyOverridden(by: exception, server: "a.test"))
    #expect(try conflict(.filter(.deny), .anyEndpoint, rules: [exception], recent: ["a.test", "b.test"]) == nil)
}

@Test func aRuleForOtherConditionsDecidesForAPart() throws {
    // Only some of the connections to the server, so the server isn't named.
    let onePort = try previewRule(.filter(.deny), hosts("a.test"), port: PortRange(443, 443))
    #expect(try conflict(.filter(.allow), hosts("a.test"), rules: [onePort])
        == .partlyOverridden(by: onePort, server: nil))
    let oneProfile = try previewRule(.filter(.deny), hosts("a.test"), profileID: activeProfile)
    #expect(try conflict(.filter(.allow), hosts("a.test"), active: activeProfile, rules: [oneProfile])
        == .partlyOverridden(by: oneProfile, server: nil))
    // It stops deciding when it ends, and the new rule doesn't.
    let temporary = try previewRule(.filter(.deny), hosts("a.test"), expiresAt: Date().addingTimeInterval(3_600))
    #expect(try conflict(.filter(.allow), hosts("a.test"), rules: [temporary])
        == .partlyOverridden(by: temporary, server: nil))
}

@Test func rulesThatTogetherDecideEverythingAreNamedOneAtATime() throws {
    let first = try previewRule(.filter(.deny), hosts("a.test"))
    let second = try previewRule(.filter(.deny), hosts("b.test"))
    #expect(try conflict(.filter(.allow), hosts("a.test", "b.test"), rules: [first, second])
        == .partlyOverridden(by: first, server: "a.test"))
}

@Test func aServerIsNotNamedWhenTheRuleStillDecidesInsideIt() throws {
    // The rule still blocks files.slack.com, which it names itself.
    let exception = try previewRule(.filter(.allow), domains("slack.com"))
    #expect(try conflict(.filter(.deny), domains("slack.com", "files.slack.com"), rules: [exception])
        == .partlyOverridden(by: exception, server: nil))
}

@Test func anAddressOnThisMacIsNotABlockedServer() throws {
    let blocklist = try previewRule(
        .filter(.deny), addresses("10.0.0.5/32"), process: .anyProcess, priority: .blocklistDeny,
        flags: .sourceManaged, source: .blocklist(sourceID: UUID()), direction: .bidirectional
    )
    #expect(try conflict(.filter(.allow), addresses("10.0.0.5/32"), direction: .incoming, rules: [blocklist]) == nil)
    #expect(try conflict(.filter(.allow), addresses("10.0.0.5/32"), rules: [blocklist]) == .overridden(by: blocklist))
}

@Test func oneBlockedServerOfSeveralIsNamed() throws {
    let blocklist = try previewRule(
        .filter(.deny), hosts("ads.test"), process: .anyProcess, priority: .blocklistDeny,
        flags: .sourceManaged, source: .blocklist(sourceID: UUID())
    )
    #expect(try conflict(.filter(.allow), hosts("a.test", "ads.test"), rules: [blocklist])
        == .partlyOverridden(by: blocklist, server: "ads.test"))
    #expect(try conflict(.filter(.allow), hosts("ads.test"), rules: [blocklist]) == .overridden(by: blocklist))
    // An exception goes above the blocklist, so nothing contradicts it.
    #expect(try conflict(.filter(.allow), hosts("ads.test"), priority: .elevatedUser, rules: [blocklist]) == nil)
}

@Test func aRuleIsNotAConflictWithItself() throws {
    let existing = try previewRule(.filter(.deny), hosts("a.test"))
    #expect(try conflict(.filter(.allow), hosts("a.test"), editing: existing.id, rules: [existing]) == nil)
    #expect(try conflict(.filter(.deny), hosts("a.test"), editing: existing.id, rules: [existing]) == nil)
}

@Test func aRuleIsJudgedInItsOwnProfileAndGroup() throws {
    let profile = UUID()
    let group = UUID()
    let high = try previewRule(.filter(.deny), .anyEndpoint, priority: .high, profileID: profile)
    #expect(try conflict(.filter(.allow), hosts("a.test"), profileID: profile, groupID: group, rules: [high])
        == .overridden(by: high))
    // Another profile's rule isn't on at the same time.
    #expect(try conflict(.filter(.allow), hosts("a.test"), profileID: UUID(), rules: [high]) == nil)
}

@Test func recentConnectionsCountOnlyWhenTheRuleDecidesNone() throws {
    let narrower = try previewRule(.filter(.deny), hosts("cdn.a.test"))
    #expect(try conflict(.filter(.allow), domains("a.test"), rules: [narrower], recent: ["cdn.a.test"])
        == .partlyOverridden(by: narrower, server: "cdn.a.test"))
    #expect(try conflict(
        .filter(.allow), domains("a.test"), rules: [narrower], recent: ["cdn.a.test", "www.a.test"]
    ) == nil)
}

private func conflict(
    _ action: RuleAction,
    _ destination: DestinationCondition,
    priority: RulePriority = .normal,
    direction: DirectionCondition = .outgoing,
    profileID: UUID? = nil,
    groupID: UUID? = nil,
    active: UUID? = nil,
    editing: UUID? = nil,
    rules: [Rule],
    recent: [String] = []
) throws -> RuleConflict? {
    let draft = ManualRuleDraft(
        action: action, priority: priority, process: .exact(try identity()), destination: destination,
        transport: .anySupportedProtocol, port: nil, direction: direction, owner: .authorizedUser,
        profileID: profileID, localGroupID: groupID, expiresAt: nil, isEnabled: true,
        reviewState: .reviewed, note: ""
    )
    return try RuleImpactPreviewEvaluator.conflict(
        draft: draft, editingRuleID: editing,
        environment: RulePreviewEnvironment(
            configuration: PolicyConfigurationDraft(
                lineageID: UUID(), authorizedUID: 501, operationMode: .alert, activeProfileID: active,
                enabledLocalGroupIDs: [], rules: rules
            ),
            samples: try recent.map(previewRow)
        )
    )
}

private func identity() throws -> ProcessIdentity {
    .developerID(try SignedCodeIdentity(teamIdentifier: "TEAM", signingIdentifier: client))
}

private func hosts(_ names: String...) throws -> DestinationCondition {
    try .normalizedExactHostnameSet(names.map { try DomainName($0) })
}

private func domains(_ names: String...) throws -> DestinationCondition {
    try .normalizedDomainSet(names.map { try DomainName($0) })
}

private func addresses(_ range: String) throws -> DestinationCondition {
    let parts = range.split(separator: "/")
    return try .normalizedIPSet([
        IPInterval(cidr: IPAddress(String(parts[0])), prefixLength: Int(parts[1]) ?? 32)
    ])
}

private func previewRow(_ name: String) throws -> MonitorEventRow {
    let identity = try identity()
    let host = try DomainName(name)
    let flow = FlowDescriptor(
        flowID: UUID(), observedAt: Date(), sourceAppIdentity: identity,
        sourceProcessIdentity: identity, owner: .user(uid: 501), direction: .outgoing,
        transportProtocol: .tcp, localEndpoint: nil,
        remoteEndpoint: Endpoint(
            address: try IPAddress("198.51.100.44"), port: 443,
            hostname: host, hostnameCoverage: .observed, classes: [],
            interfaceSnapshotGeneration: 1
        ),
        observedHostname: host, metadataConfidence: [.appIdentity, .endpoint]
    )
    return MonitorEventRow(
        event: RuntimeEvent(
            providerEpoch: UUID(), sequence: 1, occurredAt: Date(), flow: flow,
            action: .deny, reason: .concreteDecision, policy: nil
        ),
        coverage: .complete
    )
}

private func previewRule(
    _ action: RuleAction,
    _ destination: DestinationCondition,
    process: ProcessCondition? = nil,
    port: PortRange? = nil,
    priority: RulePriority = .normal,
    profileID: UUID? = nil,
    expiresAt: Date? = nil,
    isEnabled: Bool = true,
    flags: RuleFlags = [],
    source: RuleSource = .manual,
    direction: DirectionCondition = .outgoing
) throws -> Rule {
    try Rule(
        id: UUID(), lineageID: UUID(), revision: 1, action: action,
        priority: priority, process: process ?? .exact(identity()), destination: destination,
        transportProtocol: .anySupportedProtocol, port: port, direction: direction,
        owner: .authorizedUser, profileID: profileID, expiresAt: expiresAt, isEnabled: isEnabled, flags: flags,
        source: source, createdAt: Date(), modifiedAt: Date()
    )
}
