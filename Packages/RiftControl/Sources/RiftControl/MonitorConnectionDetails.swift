import Foundation
import RiftCore

/// The labels and values the inspector shows for one or more connections. A
/// value the connections don't share is left out or counted.
public struct MonitorConnectionDetails: Sendable, Equatable {
    public let apps: Int
    public let connections: Int
    /// The one server these connections reached, or nil when there are several.
    public let server: String?
    public let servers: Int
    /// The one address, unless the server is already that address.
    public let address: String?
    public let addresses: Int
    public let ports: String
    public let protocols: String
    public let direction: String

    public init(rows: [MonitorEventRow]) {
        let flows = rows.map(\.event.flow)
        apps = Set(flows.map { $0.sourceAppIdentity ?? $0.sourceProcessIdentity }).count
        connections = rows.count
        let names = Self.unique(rows.map(ReviewQueue.destinationLabel))
        servers = names.count
        server = names.count == 1 ? DisplaySanitizer.plainText(names[0]) : nil
        let addresses = Self.unique(flows.compactMap { $0.destinationEndpoint?.address.description })
        self.addresses = addresses.count
        address = addresses.count == 1 && addresses != names ? addresses[0] : nil
        ports = Self.list(Self.unique(flows.compactMap { $0.destinationEndpoint?.port }.sorted().map { String($0) }))
        protocols = Self.list(Self.unique(rows.map(MonitorQuery.protocolLabel)))
        direction = Self.list(Self.unique(flows.map {
            $0.direction == .incoming ? String(localized: "Incoming", bundle: .module)
                : String(localized: "Outgoing", bundle: .module)
        }))
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    /// The first few values, so a busy app doesn't fill the inspector.
    private static func list(_ values: [String]) -> String {
        let shown = values.prefix(3).joined(separator: ", ")
        return values.count > 3 ? String(localized: "\(shown) and \(values.count - 3) more", bundle: .module) : shown
    }
}
