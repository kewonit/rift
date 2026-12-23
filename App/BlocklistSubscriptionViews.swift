import RiftControl
import RiftCore
import SwiftUI

/// The second line under a blocklist's name: how long it is, and for a
/// subscription where it's from and when Rift last checked it.
struct BlocklistDetail: View {
    let source: BlocklistSource

    var body: some View {
        if let item = BlocklistSubscriptions.shared.items[source.id] {
            if let failure = item.lastFailure {
                HStack(spacing: RiftDesign.Spacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .accessibilityHidden(true)
                    Text(failure)
                }
            } else {
                Text(detail(item))
            }
        } else {
            Text(entries)
        }
    }

    private var entries: String {
        source.entryCount == 1
            ? String(localized: "1 server") : String(localized: "\(source.entryCount.formatted()) servers")
    }

    private func detail(_ item: BlocklistSubscription) -> String {
        let host = BlocklistSubscriptionAddress.host(of: item.url)
        guard let checked = item.lastCheckedAt else { return String(localized: "\(entries), from \(host)") }
        let when = checked.formatted(.relative(presentation: .named))
        return String(localized: "\(entries), from \(host), checked \(when)")
    }
}

/// The menu items only a subscription has: how often to check it, and
/// checking it now.
struct BlocklistSubscriptionActions: View {
    let sourceID: UUID
    let reload: @MainActor () async -> Void
    @Binding var message: SettingsMessage?
    private var subscriptions: BlocklistSubscriptions { .shared }

    var body: some View {
        if let item = subscriptions.items[sourceID] {
            Button("Update Now") {
                Task { @MainActor in
                    let result = await subscriptions.refresh(sourceID)
                    message = SettingsMessage(result, isProblem: subscriptions.items[sourceID]?.lastFailure != nil)
                    await reload()
                }
            }
            .disabled(subscriptions.refreshing.contains(sourceID))
            Picker("Check for Updates", selection: Binding(
                get: { item.effectiveInterval },
                set: { subscriptions.setInterval($0, for: sourceID) }
            )) {
                ForEach(BlocklistUpdateInterval.allCases) { Text($0.title).tag($0) }
            }
            Divider()
        }
    }
}
