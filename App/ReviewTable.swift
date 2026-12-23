import RiftControl
import SwiftUI

/// The apps and servers left to decide. An app with several servers opens to
/// show them.
struct ReviewTable: View {
    let rows: [ReviewRow]
    let artworkStore: ApplicationArtworkStore
    let now: Date
    @Binding var selection: Set<String>
    @Binding var expanded: Set<String>
    @State private var sortOrder = [KeyPathComparator(\ReviewRow.lastSeen, order: .reverse)]

    var body: some View {
        Table(of: ReviewRow.self, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("App", value: \.app) { row in
                HStack(spacing: RiftDesign.Spacing.xs + 2) {
                    if row.kind != .server {
                        ApplicationIdentityIcon(
                            identity: row.identity, fallbackSystemName: "app.dashed", size: 16, artworkStore: artworkStore
                        )
                        Text(row.app).lineLimit(1)
                    }
                }
                .accessibilityLabel(row.app)
            }
            .width(min: 126, ideal: 160, max: 260)
            TableColumn("Server", value: \.server) { row in
                Text(row.server).lineLimit(1).truncationMode(.head).help(row.server)
            }
            .width(min: 140, ideal: 320)
            TableColumn("What Happened", value: \.outcomeTitle) { row in
                Text(row.outcome.title).lineLimit(1)
            }
            .width(min: 168, ideal: 172, max: 200)
            TableColumn("Times", sortUsing: KeyPathComparator(\.times, order: .reverse)) { row in
                Text(RiftFormat.count(row.times)).monospacedDigit()
            }
            .width(min: 40, ideal: 50, max: 70)
            .alignment(.trailing)
            TableColumn("Last Seen", sortUsing: KeyPathComparator(\.lastSeen, order: .reverse)) { row in
                RelativeTimeText(date: row.lastSeen, now: now)
            }
            .width(min: 78, ideal: 88, max: 120)
        } rows: {
            ForEach(sorted) { row in
                if let children = row.children {
                    DisclosureTableRow(row, isExpanded: isExpanded(row.id)) {
                        ForEach(children.sorted(using: sortOrder)) { TableRow($0) }
                    }
                } else {
                    TableRow(row)
                }
            }
        }
        .alternatingRowBackgrounds(.disabled)
    }

    var sorted: [ReviewRow] { rows.sorted(using: sortOrder) }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } }
        )
    }
}
