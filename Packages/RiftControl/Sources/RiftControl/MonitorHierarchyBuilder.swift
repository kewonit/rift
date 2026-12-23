import RiftCore
import Foundation

public enum MonitorHierarchyBuilder {
    public static func build(
        _ rows: [MonitorDisplayRow],
        lens: MonitorLens,
        coverages: [String: MonitorRuleCoverage],
        displayNames: [ProcessIdentity: String] = [:],
        context: MonitorSearchContext = .none
    ) -> [MonitorHierarchyNode] {
        let names = displayNames.merging(context.displayNames) { first, _ in first }
        // Each row's grouping path and rule seed are computed once, not once per level.
        var countries: [IPAddress: String?] = [:]
        let entries = rows.map { row in
            Entry(
                row: row,
                path: path(for: row, lens: lens, displayNames: names, context: context),
                seed: MonitorExactRuleSeed.make(from: row.source),
                country: country(of: row.source.event.flow, context: context, cache: &countries),
                firstContact: context.firstSeen.isEmpty ? nil : context.firstSeen.date(for: row.source)
            )
        }
        if lens == .ungrouped {
            return entries.map { connection($0, coverages: coverages) }
        }
        return group(entries, depth: 0, parentID: lens.rawValue, coverages: coverages)
    }

    public static func node(
        forEventID eventID: String,
        in nodes: [MonitorHierarchyNode]
    ) -> MonitorHierarchyNode? {
        for node in nodes {
            if node.eventID == eventID { return node }
            if let children = node.children,
               let match = self.node(forEventID: eventID, in: children) {
                return match
            }
        }
        return nil
    }

    public static func node(
        withID id: String,
        in nodes: [MonitorHierarchyNode]
    ) -> MonitorHierarchyNode? {
        for node in nodes {
            if node.id == id { return node }
            if let children = node.children,
               let match = self.node(withID: id, in: children) {
                return match
            }
        }
        return nil
    }

    private struct Entry {
        let row: MonitorDisplayRow
        let path: [Component]
        let seed: MonitorExactRuleSeed?
        let country: String?
        let firstContact: Date?
    }

    private static func country(
        of flow: FlowDescriptor,
        context: MonitorSearchContext,
        cache: inout [IPAddress: String?]
    ) -> String? {
        guard let address = flow.remoteEndpoint?.address else { return nil }
        if let cached = cache[address] { return cached }
        let group = MonitorCountryGroup(flow, context: context)
        let title = group.isKnown ? group.title : nil
        cache[address] = .some(title)
        return title
    }

    private struct Component: Hashable {
        let kind: MonitorHierarchyKind
        let key: String
        let title: String
        let subtitle: String?
    }

    private static func group(
        _ entries: [Entry],
        depth: Int,
        parentID: String,
        coverages: [String: MonitorRuleCoverage]
    ) -> [MonitorHierarchyNode] {
        guard entries.contains(where: { depth < $0.path.count }) else {
            return entries.map { leaf($0, parentID: parentID, coverages: coverages) }
        }
        var order: [Component] = []
        var grouped: [Component: [Entry]] = [:]
        for entry in entries {
            guard depth < entry.path.count else { continue }
            let component = entry.path[depth]
            if grouped[component] == nil { order.append(component) }
            grouped[component, default: []].append(entry)
        }
        return order.map { component in
            let memberEntries = grouped[component] ?? []
            let members = memberEntries.map(\.row)
            let id = parentID + "/" + component.kind.rawValue + ":" + escape(component.key)
            let children = group(memberEntries, depth: depth + 1, parentID: id, coverages: coverages)
            let seeds = memberEntries.compactMap(\.seed)
            let exactSeed = seeds.count == members.count
                && seeds.dropFirst().allSatisfy { $0 == seeds.first } ? seeds.first : nil
            var node = MonitorHierarchyNode(
                id: id,
                kind: component.kind,
                title: DisplaySanitizer.plainText(component.title),
                subtitle: component.subtitle.map { DisplaySanitizer.plainText($0) },
                aggregate: MonitorAggregate(rows: members.map(\.source)),
                ruleCoverage: MonitorCoverageEvaluator.aggregate(members.map {
                    coverages[$0.id] ?? MonitorRuleCoverage(state: .noRule)
                }),
                eventIDs: Set(members.map(\.id)),
                eventID: nil,
                exactRuleSeed: exactSeed,
                ruleSeedEventID: exactSeed == nil ? nil : members.first?.id,
                presentationIdentity: presentationIdentity(component.kind, members.first),
                children: children
            )
            let countries = Set(memberEntries.compactMap(\.country))
            node.country = countries.count > 1
                ? String(localized: "\(countries.count) countries", bundle: .module)
                : countries.first
            node.firstContact = memberEntries.compactMap(\.firstContact).min()
            return node
        }
    }

    /// One connection inside a group. The group already names the server, so
    /// this says when and on which port.
    private static func leaf(
        _ entry: Entry,
        parentID: String,
        coverages: [String: MonitorRuleCoverage]
    ) -> MonitorHierarchyNode {
        let event = entry.row.source.event
        let time = event.occurredAt.formatted(.dateTime.month(.abbreviated).day().hour().minute().second())
        let port = event.flow.destinationEndpoint?.port
        return single(
            entry, id: parentID + "/flow:" + entry.row.id, title: time,
            subtitle: port.map { String(localized: "Port \(String($0))", bundle: .module) },
            identity: nil, coverages: coverages
        )
    }

    /// One connection in the list that isn't grouped, which has a column for
    /// the app and one for the server.
    private static func connection(
        _ entry: Entry,
        coverages: [String: MonitorRuleCoverage]
    ) -> MonitorHierarchyNode {
        let flow = entry.row.source.event.flow
        return single(
            entry, id: "connection/flow:" + entry.row.id,
            title: DisplaySanitizer.plainText(ReviewQueue.destinationLabel(entry.row.source)),
            subtitle: routeSubtitle(flow),
            identity: flow.sourceAppIdentity ?? flow.sourceProcessIdentity, coverages: coverages
        )
    }

    private static func single(
        _ entry: Entry,
        id: String,
        title: String,
        subtitle: String?,
        identity: ProcessIdentity?,
        coverages: [String: MonitorRuleCoverage]
    ) -> MonitorHierarchyNode {
        let row = entry.row
        var node = MonitorHierarchyNode(
            id: id,
            kind: .flow,
            title: title,
            subtitle: subtitle,
            aggregate: MonitorAggregate(rows: [row.source]),
            ruleCoverage: coverages[row.id] ?? MonitorRuleCoverage(state: .noRule),
            eventIDs: [row.id],
            eventID: row.id,
            exactRuleSeed: entry.seed,
            ruleSeedEventID: entry.seed == nil ? nil : row.id,
            presentationIdentity: identity,
            children: nil
        )
        node.country = entry.country
        node.firstContact = entry.firstContact
        return node
    }

    private static func path(
        for row: MonitorDisplayRow,
        lens: MonitorLens,
        displayNames: [ProcessIdentity: String],
        context: MonitorSearchContext
    ) -> [Component] {
        let source = row.source
        let flow = source.event.flow
        let identity = flow.sourceAppIdentity ?? flow.sourceProcessIdentity
        let app = identity.flatMap { displayNames[$0] } ?? MonitorQuery.applicationLabel(source)
        let appKey = String(reflecting: identity)
        let appComponent = Component(
            kind: .application, key: appKey, title: app, subtitle: nil
        )
        let helper = helperComponent(flow)
        switch lens {
        case .application, .ungrouped:
            return [appComponent] + helper + hostnameComponents(flow, subtitle: routeSubtitle(flow))
        case .hostname:
            return hostnameComponents(flow) + [appComponent] + helper
        case .domain:
            let domain = MonitorDomainGroup(flow)
            let domainComponent = Component(kind: .domain, key: domain.key, title: domain.title, subtitle: nil)
            return [domainComponent, appComponent] + helper
                + hostnameComponents(flow, subtitle: routeSubtitle(flow))
        case .country:
            let country = MonitorCountryGroup(flow, context: context)
            let countryComponent = Component(
                kind: .country, key: country.key, title: country.title, subtitle: nil
            )
            return [countryComponent, appComponent] + helper
                + hostnameComponents(flow, subtitle: routeSubtitle(flow))
        }
    }

    private static func hostnameComponents(
        _ flow: FlowDescriptor,
        subtitle: String? = nil
    ) -> [Component] {
        if flow.metadataConfidence.contains(.observedHostname),
           let hostname = flow.observedHostname {
            return [Component(
                kind: .hostname,
                key: "observed-hostname:" + hostname.ascii,
                title: hostname.ascii,
                subtitle: subtitle
            )]
        }
        // A connection that arrived without a name is listed by its address.
        guard let endpoint = flow.destinationEndpoint else {
            return [Component(
                kind: .hostname, key: "hostname-unavailable",
                title: String(localized: "Unknown server", bundle: .module), subtitle: subtitle
            )]
        }
        return [Component(
            kind: .address,
            key: "destination-address:" + endpoint.address.description,
            title: endpoint.address.description,
            subtitle: subtitle
        )]
    }

    private static func helperComponent(_ flow: FlowDescriptor) -> [Component] {
        guard let app = flow.sourceAppIdentity,
              let process = flow.sourceProcessIdentity,
              app != process else { return [] }
        return [Component(
            kind: .helper,
            key: String(reflecting: process),
            title: MonitorQuery.identityLabel(process),
            subtitle: String(localized: "Helper", bundle: .module)
        )]
    }

    private static func presentationIdentity(
        _ kind: MonitorHierarchyKind,
        _ row: MonitorDisplayRow?
    ) -> ProcessIdentity? {
        guard let flow = row?.source.event.flow else { return nil }
        if kind == .application { return flow.sourceAppIdentity ?? flow.sourceProcessIdentity }
        if kind == .helper { return flow.sourceProcessIdentity }
        return nil
    }

    /// Says where a connection went when it isn't the ordinary case of an
    /// outgoing connection to the internet.
    private static func routeSubtitle(_ flow: FlowDescriptor) -> String? {
        // The peer's network, so an incoming connection from the internet
        // isn't labeled local because this Mac's own address is.
        let classes = flow.remoteEndpoint?.classes ?? []
        let locality: String? =
            if classes.contains(.loopback) { String(localized: "This Mac", bundle: .module) }
            else if classes.contains(.bonjour) { "Bonjour" }
            else if classes.contains(.broadcast) { String(localized: "Broadcast", bundle: .module) }
            else if classes.contains(.multicast) { String(localized: "Multicast", bundle: .module) }
            else if classes.contains(.localNetwork) { String(localized: "Local network", bundle: .module) }
            else if classes.contains(.linkLocal) { String(localized: "Local network", bundle: .module) }
            else { nil }
        let incoming = flow.direction == .incoming ? String(localized: "Incoming", bundle: .module) : nil
        let parts = [incoming, locality].compactMap { $0 }
        return parts.isEmpty ? nil : parts.formatted(.list(type: .and, width: .narrow))
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "/", with: "\\/")
    }
}
