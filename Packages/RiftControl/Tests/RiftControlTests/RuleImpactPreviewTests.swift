import RiftControl
import RiftCore
import RiftIPC
import Foundation
import Testing

private let client = "preview.client"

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

@Test func aRuleThatWinsIsFound() throws {
    let port = try PortRange(443, 443)
    let narrower = try previewRule(.filter(.deny), hosts("a.test"), port: port)
    #expect(try conflict(.filter(.allow), hosts("a.test"), rules: [narrower]) == .overridden(by: narrower, server: nil))
    let high = try previewRule(.filter(.deny), .anyEndpoint, priority: .high)
    #expect(try conflict(.filter(.allow), hosts("a.test"), rules: [high]) == .overridden(by: high, server: nil))
    #expect(try conflict(.filter(.allow), .anyEndpoint, rules: [high]) == .overridden(by: high, server: nil))
}

@Test func oneBlockedServerOfSeveralIsNamed() throws {
    let blocklist = try previewRule(
        .filter(.deny), hosts("ads.test"), process: .anyProcess, priority: .blocklistDeny,
        flags: .sourceManaged, source: .blocklist(sourceID: UUID())
    )
    #expect(try conflict(.filter(.allow), hosts("a.test", "ads.test"), rules: [blocklist])
        == .overridden(by: blocklist, server: "ads.test"))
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
        == .overridden(by: high, server: nil))
    // Another profile's rule isn't on at the same time.
    #expect(try conflict(.filter(.allow), hosts("a.test"), profileID: UUID(), rules: [high]) == nil)
}

@Test func recentConnectionsCountOnlyWhenTheRuleDecidesNone() throws {
    let narrower = try previewRule(.filter(.deny), hosts("cdn.a.test"))
    #expect(try conflict(.filter(.allow), domains("a.test"), rules: [narrower], recent: ["cdn.a.test"])
        == .overridden(by: narrower, server: nil))
    #expect(try conflict(
        .filter(.allow), domains("a.test"), rules: [narrower], recent: ["cdn.a.test", "www.a.test"]
    ) == nil)
}

private func conflict(
    _ action: RuleAction,
    _ destination: DestinationCondition,
    priority: RulePriority = .normal,
    profileID: UUID? = nil,
    groupID: UUID? = nil,
    editing: UUID? = nil,
    rules: [Rule],
    recent: [String] = []
) throws -> RuleConflict? {
    let draft = ManualRuleDraft(
        action: action, priority: priority, process: .exact(try identity()), destination: destination,
        transport: .anySupportedProtocol, port: nil, direction: .outgoing, owner: .authorizedUser,
        profileID: profileID, localGroupID: groupID, expiresAt: nil, isEnabled: true,
        reviewState: .reviewed, note: ""
    )
    return try RuleImpactPreviewEvaluator.conflict(
        draft: draft, editingRuleID: editing,
        environment: RulePreviewEnvironment(
            configuration: PolicyConfigurationDraft(
                lineageID: UUID(), authorizedUID: 501, operationMode: .alert, activeProfileID: nil,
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
    isEnabled: Bool = true,
    flags: RuleFlags = [],
    source: RuleSource = .manual
) throws -> Rule {
    try Rule(
        id: UUID(), lineageID: UUID(), revision: 1, action: action,
        priority: priority, process: process ?? .exact(identity()), destination: destination,
        transportProtocol: .anySupportedProtocol, port: port, direction: .outgoing,
        owner: .authorizedUser, profileID: profileID, isEnabled: isEnabled, flags: flags,
        source: source, createdAt: Date(), modifiedAt: Date()
    )
}
