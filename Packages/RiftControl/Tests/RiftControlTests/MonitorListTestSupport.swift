import Foundation
import RiftCore
import RiftIPC
@testable import RiftControl

let listNow = Date(timeIntervalSince1970: 1_786_444_800)

func listApp(_ name: String) throws -> ProcessIdentity {
    .developerID(try SignedCodeIdentity(teamIdentifier: "TEAM", signingIdentifier: name))
}

/// One connection, `age` seconds before `listNow`.
func listRow(
    _ app: String,
    _ host: String?,
    address: String = "203.0.113.10",
    port: UInt16 = 443,
    age: TimeInterval = 0,
    action: FilterAction = .allow,
    reason: RuntimeEventReason = .concreteDecision,
    direction: TrafficDirection = .outgoing,
    received: UInt64? = nil
) throws -> MonitorEventRow {
    let identity = try listApp(app)
    let name = try host.map { try DomainName($0) }
    let date = listNow.addingTimeInterval(-age)
    let endpoint = Endpoint(
        address: try IPAddress(address), port: port, hostname: name,
        hostnameCoverage: name == nil ? .absent : .observed, classes: [], interfaceSnapshotGeneration: 0
    )
    let flow = FlowDescriptor(
        flowID: UUID(), observedAt: date, sourceAppIdentity: identity, sourceProcessIdentity: identity,
        owner: .user(uid: 501), direction: direction, transportProtocol: .tcp,
        localEndpoint: direction == .incoming ? endpoint : nil, remoteEndpoint: endpoint,
        observedHostname: direction == .outgoing ? name : nil,
        metadataConfidence: name == nil ? [.appIdentity, .endpoint, .owner]
            : [.appIdentity, .endpoint, .observedHostname, .owner]
    )
    return MonitorEventRow(
        event: RuntimeEvent(
            providerEpoch: UUID(), sequence: 1, occurredAt: date, flow: flow,
            action: action, reason: reason, policy: nil
        ),
        coverage: .complete, bytesInbound: received
    )
}

func listNodes(
    _ rows: [MonitorEventRow],
    lens: MonitorLens = .application,
    coverages: [String: MonitorRuleCoverage] = [:],
    context: MonitorSearchContext = .none
) -> [MonitorHierarchyNode] {
    MonitorHierarchyBuilder.build(
        MonitorQuery.filter(rows, search: "", lens: lens, now: listNow),
        lens: lens, coverages: coverages, context: context
    )
}

func listMembers(_ node: MonitorHierarchyNode, _ rows: [MonitorEventRow]) -> [MonitorEventRow] {
    rows.filter { node.eventIDs.contains($0.id) }.sorted { $0.event.occurredAt > $1.event.occurredAt }
}

func listAppName(_ row: MonitorEventRow) -> String { MonitorQuery.applicationLabel(row) }
