import RiftControl
import RiftCore
import Foundation
import Testing

@Test func destinationEditorNormalizesAndRejectsMixedTypes() throws {
    let parsed = try DestinationEditorParser.parse(
        "203.0.113.8, 203.0.113.8\n203.0.113.0/24",
        domainsIncludeChildren: false
    )
    guard case .ipSet(let values) = parsed else { Issue.record("Expected IP set"); return }
    #expect(values.count == 2)
    #expect(throws: DestinationEditorError.mixedTypes) {
        try DestinationEditorParser.parse("example.test, 203.0.113.8", domainsIncludeChildren: false)
    }
}

@Test func destinationEditorKeepsManualHostnamesExactUntilPSLValidationExists() throws {
    let destination = try DestinationEditorParser.parse(
        "api.example.test, cdn.example.test",
        domainsIncludeChildren: false
    )
    guard case .exactHostnameSet(let values) = destination else {
        Issue.record("Expected exact hostnames")
        return
    }
    #expect(values.map(\.ascii) == ["api.example.test", "cdn.example.test"])
    #expect(throws: DestinationEditorError.childDomainsUnavailable) {
        try DestinationEditorParser.parse(
            "example.test",
            domainsIncludeChildren: true
        )
    }
}

@Test func interactiveEditCanCreateDeliberateBlocklistException() throws {
    let now = Date(timeIntervalSince1970: 1_000)
    let identity = ProcessIdentity.developerID(try SignedCodeIdentity(
        teamIdentifier: "TEAMID1234",
        signingIdentifier: "com.example.client"
    ))
    let destination = try DestinationCondition.normalizedExactHostnameSet([
        DomainName("api.example.com"),
    ])
    let rule = try Rule(
        id: UUID(), lineageID: UUID(), revision: 1, action: .filter(.allow), priority: .normal,
        process: .anyProcess, destination: .anyEndpoint,
        transportProtocol: .anySupportedProtocol, port: nil, direction: .outgoing,
        owner: .authorizedUser, createdAt: now, modifiedAt: now
    )
    let edited = try RuleMutation.edited(
        rule,
        action: .filter(.allow),
        priority: .elevatedUser,
        process: .exact(identity),
        destination: destination,
        transport: rule.transportProtocol,
        port: rule.port,
        direction: rule.direction,
        owner: rule.owner,
        profileID: rule.profileID,
        localGroupID: rule.localGroupID,
        expiresAt: rule.expiresAt,
        isEnabled: rule.isEnabled,
        reviewState: rule.reviewState,
        note: rule.notes,
        now: now.addingTimeInterval(1)
    )
    #expect(edited.priority == .elevatedUser)
    #expect(edited.revision == 2)
}

@Test func interactiveEditAppliesEveryMutableManualCondition() throws {
    let now = Date(timeIntervalSince1970: 2_000)
    let profileID = UUID()
    let groupID = UUID()
    let identity = ProcessIdentity.developerID(try SignedCodeIdentity(
        teamIdentifier: "TEAMID1234",
        signingIdentifier: "com.example.client"
    ))
    let rule = try Rule(
        id: UUID(), lineageID: UUID(), revision: 1, action: .filter(.allow), priority: .normal,
        process: .anyProcess, destination: .anyEndpoint,
        transportProtocol: .anySupportedProtocol, port: nil, direction: .outgoing,
        owner: .authorizedUser, createdAt: now, modifiedAt: now
    )
    let destination = try DestinationCondition.normalizedIPSet([
        IPInterval(exact: try IPAddress("203.0.113.9"))
    ])
    let dnsPort = try PortRange(53, 53)
    let edited = try RuleMutation.edited(
        rule,
        action: .notification(.notify),
        priority: .normal,
        process: .exact(identity),
        destination: destination,
        transport: .udp,
        port: dnsPort,
        direction: .bidirectional,
        owner: .system,
        profileID: profileID,
        localGroupID: groupID,
        expiresAt: now.addingTimeInterval(3_600),
        isEnabled: false,
        reviewState: .unreviewed,
        note: "review DNS helper",
        now: now.addingTimeInterval(1)
    )

    #expect(edited.action == .notification(.notify))
    #expect(edited.process == .exact(identity))
    #expect(edited.destination == destination)
    #expect(edited.transportProtocol == .udp)
    #expect(edited.port == dnsPort)
    #expect(edited.direction == .bidirectional)
    #expect(edited.owner == .system)
    #expect(edited.profileID == profileID)
    #expect(edited.localGroupID == groupID)
    #expect(!edited.isEnabled)
    #expect(edited.reviewState == .unreviewed)
    #expect(edited.notes == "review DNS helper")
}
