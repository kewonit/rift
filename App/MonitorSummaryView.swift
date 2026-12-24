import RiftControl
import SwiftUI

/// The inspector with nothing selected: what the connections in the list add
/// up to.
struct MonitorSummaryView: View {
    let summary: MonitorSummary

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RiftDesign.Spacing.l) {
                Text("Summary")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if summary.connections == 0 {
                    Text("No connections.").foregroundStyle(.secondary)
                } else {
                    totals
                    list("Top Apps", summary.topApps)
                    list("Top Servers", summary.topHostnames)
                    list("Top Countries", summary.topCountries)
                }
            }
            .labeledContentStyle(RiftInspectorRowStyle())
            .padding(RiftDesign.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 7) {
            count("Connections", summary.connections)
            count("Apps", summary.apps)
            count("Servers", summary.hostnames)
            count("Blocked", summary.blocked)
            count("No rule", summary.undecided)
            if summary.incoming > 0 { count("Incoming", summary.incoming) }
            LabeledContent("Received") { RiftBytesText(bytes: summary.bytesInbound) }
            LabeledContent("Sent") { RiftBytesText(bytes: summary.bytesOutbound) }
        }
    }

    private func count(_ title: LocalizedStringKey, _ value: Int) -> some View {
        LabeledContent(title) { Text(RiftFormat.count(value)).monospacedDigit() }
    }

    @ViewBuilder
    private func list(_ title: LocalizedStringKey, _ entries: [MonitorSummary.Entry]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(entries) { entry in
                    HStack(spacing: RiftDesign.Spacing.s) {
                        Text(entry.title).lineLimit(1).truncationMode(.head).help(entry.title)
                        Spacer(minLength: RiftDesign.Spacing.s)
                        Text(RiftFormat.count(entry.connections)).monospacedDigit()
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
