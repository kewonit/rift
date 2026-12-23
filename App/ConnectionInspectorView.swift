import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// What the selected connections are and why they were allowed or blocked.
struct ConnectionInspectorView: View {
    let nodes: [MonitorHierarchyNode]
    /// The connections behind the rows, newest first.
    let rows: [MonitorEventRow]
    let artworkStore: ApplicationArtworkStore
    /// The clock relative times count from.
    let now: Date
    let showRules: (MonitorHierarchyNode) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RiftDesign.Spacing.l) {
                if nodes.count == 1 {
                    ConnectionDetailsView(
                        node: nodes[0], rows: rows, artworkStore: artworkStore, now: now,
                        showRules: { showRules(nodes[0]) }
                    )
                } else {
                    ConnectionsSelectionView(nodes: nodes, rows: rows)
                }
            }
            .labeledContentStyle(RiftInspectorRowStyle())
            .padding(RiftDesign.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Several rows: how many, and what they add up to.
private struct ConnectionsSelectionView: View {
    let nodes: [MonitorHierarchyNode]
    let rows: [MonitorEventRow]

    var body: some View {
        let details = MonitorConnectionDetails(rows: rows)
        let total = MonitorAggregate(rows: rows)
        Text("\(RiftFormat.count(details.connections)) Connections Selected")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: 7) {
            LabeledContent("Apps") { Text(RiftFormat.count(details.apps)).monospacedDigit() }
            LabeledContent("Servers") { Text(RiftFormat.count(details.servers)).monospacedDigit() }
            LabeledContent("Blocked") { Text(RiftFormat.count(total.denied)).monospacedDigit() }
            LabeledContent("Received") {
                RiftBytesText(bytes: total.bytesInbound, partial: total.coverage != .complete)
            }
            LabeledContent("Sent") {
                RiftBytesText(bytes: total.bytesOutbound, partial: total.coverage != .complete)
            }
        }
    }
}

/// One row: its name, what happened and why, then labels and values.
private struct ConnectionDetailsView: View {
    let node: MonitorHierarchyNode
    let rows: [MonitorEventRow]
    let artworkStore: ApplicationArtworkStore
    let now: Date
    let showRules: () -> Void
    @AppStorage("connectionDetailsShown") private var showsDetails = false
    @State private var developerPolicy: InternetAccessPolicy?

    private var newest: MonitorEventRow? { rows.first }
    private var isApp: Bool { node.kind == .application || node.kind == .helper }

    private var app: ProcessIdentity? {
        newest.flatMap { $0.event.flow.sourceAppIdentity ?? $0.event.flow.sourceProcessIdentity }
    }

    var body: some View {
        let details = MonitorConnectionDetails(rows: rows)
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.s) {
            header(details)
            Text(MonitorDecisionSentence.text(rows: rows, aggregate: node.aggregate, coverage: node.ruleCoverage))
                .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 7) {
            values(details)
            rule
        }
        if details.apps == 1, let newest {
            ConnectionExplanationView(
                identity: newest.event.flow.sourceProcessIdentity ?? newest.event.flow.sourceAppIdentity,
                fallbackName: MonitorQuery.applicationLabel(newest),
                host: newest.event.flow.observedHostname?.ascii
                    ?? newest.event.flow.remoteEndpoint?.address.description,
                developer: developerPolicy?.explanation(for: InternetAccessPolicyQuery(flow: newest.event.flow)),
                showsConsequences: true
            )
            .task(id: app) {
                developerPolicy = nil
                let policy = await DeveloperPolicyStore.shared.policy(for: app, artworkStore: artworkStore)
                guard !Task.isCancelled else { return }
                developerPolicy = policy
            }
            DisclosureGroup("Details", isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: 7) { processDetails(newest) }
                    .padding(.top, 7)
            }
        }
    }

    // MARK: Header

    private func header(_ details: MonitorConnectionDetails) -> some View {
        HStack(spacing: RiftDesign.Spacing.s) {
            if details.apps == 1, let app {
                ApplicationIdentityIcon(
                    identity: node.kind == .helper ? node.presentationIdentity : app,
                    fallbackSystemName: node.kind == .helper ? "gearshape.2" : "app.dashed",
                    size: 32, artworkStore: artworkStore
                )
            }
            Group {
                if isApp {
                    ApplicationNameText(identity: node.presentationIdentity, fallback: node.title, artworkStore: artworkStore)
                } else {
                    Text(title(details))
                }
            }
            .font(.headline)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        }
    }

    /// A single connection's row is named by its time, so it's named by its
    /// server here.
    private func title(_ details: MonitorConnectionDetails) -> String {
        node.kind == .flow ? details.server ?? node.title : node.title
    }

    // MARK: Labels and values

    @ViewBuilder
    private func values(_ details: MonitorConnectionDetails) -> some View {
        if details.connections > 1 {
            LabeledContent("Connections") { Text(RiftFormat.count(details.connections)).monospacedDigit() }
        }
        if !isApp {
            if details.apps == 1 {
                LabeledContent("App") {
                    ApplicationNameText(
                        identity: app, fallback: newest.map(MonitorQuery.applicationLabel) ?? "", artworkStore: artworkStore
                    )
                }
            } else {
                LabeledContent("Apps") { Text(RiftFormat.count(details.apps)).monospacedDigit() }
            }
        }
        if details.servers > 1 {
            LabeledContent("Servers") { Text(RiftFormat.count(details.servers)).monospacedDigit() }
        } else if let server = details.server, server != title(details) {
            text(String(localized: "Server"), server)
        }
        if let address = details.address {
            text(String(localized: "Address"), address)
        } else if details.servers == 1, details.addresses > 1 {
            LabeledContent("Addresses") { Text(RiftFormat.count(details.addresses)).monospacedDigit() }
        }
        if !details.ports.isEmpty { LabeledContent("Port") { Text(details.ports).monospacedDigit() } }
        LabeledContent("Protocol") { Text(details.protocols) }
        if let country = node.country, country != node.title {
            LabeledContent("Country") { Text(country) }
        }
        LabeledContent("Direction") { Text(details.direction) }
        if node.firstSeen != node.aggregate.lastSeen { time("First Seen", node.firstSeen) }
        time("Last Seen", node.aggregate.lastSeen)
        LabeledContent("Received") {
            RiftBytesText(bytes: node.aggregate.bytesInbound, partial: node.aggregate.coverage != .complete)
        }
        LabeledContent("Sent") {
            RiftBytesText(bytes: node.aggregate.bytesOutbound, partial: node.aggregate.coverage != .complete)
        }
    }

    /// A value that can be long, on as many lines as it needs. Nothing in a
    /// name or path is cut off here.
    private func text(_ title: String, _ value: String) -> some View {
        LabeledContent {
            Text(value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        } label: {
            Text(title).fixedSize()
        }
    }

    private func time(_ title: LocalizedStringKey, _ date: Date) -> some View {
        let isToday = Calendar.autoupdatingCurrent.isDate(date, inSameDayAs: now)
        return LabeledContent(title) {
            Text(date.formatted(date: isToday ? .omitted : .abbreviated, time: isToday ? .standard : .shortened))
                .monospacedDigit()
        }
    }

    // MARK: Rule

    @ViewBuilder
    private var rule: some View {
        let coverage = node.ruleCoverage
        text(String(localized: "Rule"), ruleText)
        if !coverage.ruleIDs.isEmpty {
            Button(coverage.winningRuleID == nil && coverage.ruleIDs.count > 1 ? "Show Rules" : "Show Rule", action: showRules)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var ruleText: String {
        let coverage = node.ruleCoverage
        if monitorCoveragePending(coverage.state) || coverage.state == .historicalRuleMissing {
            return monitorCoverageLabel(coverage.state)
        }
        if let summary = coverage.winningRuleSummary { return summary }
        if let word = node.ruleWord { return word }
        return coverage.ruleIDs.count > 1
            ? String(localized: "\(coverage.ruleIDs.count) rules") : String(localized: "None")
    }

    // MARK: Details

    @ViewBuilder
    private func processDetails(_ row: MonitorEventRow) -> some View {
        let flow = row.event.flow
        if let identity = flow.sourceProcessIdentity ?? flow.sourceAppIdentity {
            text(String(localized: "Signed By"), ConnectionAlertFacts.signerLabel(for: identity))
        }
        // The process ID is the one this connection had. It may belong to
        // another process by now, so it's only shown, never acted on.
        ForEach(ProcessDetailsPresentation.rows(for: row.event.processes)) { process in
            text(process.title, process.value)
        }
        if flow.sourceAppIdentity != nil, let helper = flow.sourceProcessIdentity, helper != flow.sourceAppIdentity {
            text(String(localized: "Helper"), DisplaySanitizer.plainText(MonitorQuery.identityLabel(helper)))
        }
        LabeledContent("Traffic Counts") {
            Text(node.aggregate.coverage == .complete ? "Complete" : "At least this much")
        }
    }
}
