import Foundation
import RiftCore
import RiftIPC
import Testing
@testable import RiftControl

private let epoch = UUID()
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func event(
    _ sequence: UInt64, app: String = "mail", host: String?, action: FilterAction = .deny
) throws -> RuntimeEvent {
    let identity = ProcessIdentity.developerID(try SignedCodeIdentity(teamIdentifier: "TEAM", signingIdentifier: app))
    let time = start.addingTimeInterval(TimeInterval(sequence))
    return RuntimeEvent(
        providerEpoch: epoch, sequence: sequence, occurredAt: time,
        flow: FlowDescriptor(
            flowID: UUID(), observedAt: time, sourceAppIdentity: identity, sourceProcessIdentity: identity,
            owner: .user(uid: 501), direction: .outgoing, transportProtocol: .tcp, localEndpoint: nil,
            remoteEndpoint: Endpoint(
                address: try IPAddress("198.51.100.8"), port: 443, hostname: try host.map { try DomainName($0) },
                hostnameCoverage: host == nil ? .absent : .observed, classes: [], interfaceSnapshotGeneration: 0
            ),
            observedHostname: nil, metadataConfidence: [.endpoint]
        ),
        action: action, reason: .concreteDecision, policy: nil
    )
}

private func servers(_ rows: [MonitorEventRow]) -> [String] { rows.map(RecentlyBlocked.server) }

@Test func onlyBlockedConnectionsAreListedOncePerAppAndServer() throws {
    let rows = try [
        event(5, host: "ads.example.com"),
        event(4, host: "ads.example.com"),
        event(3, host: "www.example.com", action: .allow),
        event(2, app: "news", host: "ads.example.com"),
        event(1, host: nil),
    ].map { MonitorEventRow(event: $0, coverage: .complete) }
    let blocked = RecentlyBlocked.rows(in: rows, limit: 10)
    #expect(blocked.map(\.event.sequence) == [5, 2, 1])
    #expect(servers(blocked) == ["ads.example.com", "ads.example.com", "198.51.100.8"])
    #expect(RecentlyBlocked.rows(in: rows, limit: 1).count == 1)
    #expect(RecentlyBlocked.rows(in: rows, limit: 0).isEmpty)
}

@Test func savedHistoryFindsBlockedConnectionsBehindManyAllowedOnes() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let opened = try HistoryDatabase.openRecovering(at: directory.appendingPathComponent("history.sqlite"))
    let history = HistoryRepository(database: opened.database)
    let old = try event(1, host: "old.example.com")
    let recent = try event(100, host: "ads.example.com")
    let allowed = try (101...400).map { try event(UInt64($0), host: "www.example.com", action: .allow) }
    try await history.ingest(
        RuntimeEventBatch(providerEpoch: epoch, events: [old, recent], droppedCount: 0), now: start, runtimeInstanceID: UUID()
    )
    for chunk in stride(from: 0, to: allowed.count, by: 100) {
        try await history.ingest(
            RuntimeEventBatch(providerEpoch: epoch, events: Array(allowed[chunk..<chunk + 100]), droppedCount: 0),
            now: start, runtimeInstanceID: UUID()
        )
    }
    #expect(servers(try await history.recentlyBlocked(limit: 5, since: start)) == ["ads.example.com", "old.example.com"])
    #expect(servers(try await history.recentlyBlocked(limit: 1, since: start)) == ["ads.example.com"])
    #expect(servers(try await history.recentlyBlocked(limit: 5, since: start.addingTimeInterval(50))) == ["ads.example.com"])
    #expect(try await history.recentlyBlocked(limit: 0, since: start).isEmpty)
}
