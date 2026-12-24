import RiftControl
import SwiftUI

/// Subscribes to a `.lsrules` file at a web address: Rift reads the file
/// first and says what it would add, then the person confirms.
struct RuleGroupSubscribeSheet: View {
    /// What happened, and the new group, once subscribed.
    let finished: @MainActor (String, UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var interval: BlocklistUpdateInterval = .daily
    @State private var holdsNewAllowRules = true
    @State private var pending: PendingRuleGroupSubscription?
    @State private var working = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.m) {
            Text("Subscribe to a Rule Group").font(.headline)
            Form {
                TextField("Address:", text: $address, prompt: Text(verbatim: "https://example.com/rules.lsrules"))
                    .textContentType(.URL)
                    .disabled(pending != nil || working)
                    .onSubmit(check)
                Picker("Check for updates:", selection: $interval) {
                    ForEach(BlocklistUpdateInterval.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Toggle("Keep new Allow rules off", isOn: $holdsNewAllowRules)
                    .help("An Allow rule that arrives in an update stays off until you turn it on. High-priority rules always do.")
            }
            Text("Rift adds the rules in a .lsrules file as a group. Each update replaces them, including your edits. The file’s server sees your IP address.")
                .fixedSize(horizontal: false, vertical: true)
            if let pending { Text(pending.summary).fixedSize(horizontal: false, vertical: true) }
            if let message {
                Label {
                    Text(message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if pending == nil {
                    Button("Check File", action: check)
                        .keyboardShortcut(.defaultAction)
                        .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                } else {
                    Button("Subscribe", action: subscribe).keyboardShortcut(.defaultAction).disabled(working)
                }
            }
        }
        .padding(RiftDesign.Spacing.l)
        .frame(width: 460)
    }

    private func check() {
        guard !working, pending == nil else { return }
        working = true
        message = nil
        Task { @MainActor in
            defer { working = false }
            do {
                pending = try await RuleGroupSubscriptions.shared.preview(address: address)
            } catch {
                message = String(localized: "Couldn’t read the file. \(RuleGroupSubscriptions.message(for: error))")
            }
        }
    }

    private func subscribe() {
        guard let pending, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let (result, groupID) = try await RuleGroupSubscriptions.shared.subscribe(
                    pending, interval: interval, holdsNewAllowRules: holdsNewAllowRules
                )
                let added = String(localized: "Subscribed. \(pending.ruleCount) rules added.")
                finished(result.requiresAttention ? "\(added) \(result.message)" : added, groupID)
                dismiss()
            } catch {
                message = String(localized: "Couldn’t subscribe. \(RuleGroupSubscriptions.message(for: error))")
            }
        }
    }
}

/// Shown for a subscribed group when an update is waiting for the person or
/// the last check failed.
struct RuleGroupSubscriptionBar: View {
    let item: RuleGroupSubscription
    let model: RulesWorkspaceController

    static func isNeeded(for item: RuleGroupSubscription) -> Bool {
        !item.pendingRuleIDs.isEmpty || item.lastFailure != nil
    }

    var body: some View {
        let count = item.pendingRuleIDs.count
        if count > 0 {
            RiftMessageBar(message: count == 1
                ? String(localized: "An update added an Allow rule that’s off until you turn it on.")
                : String(localized: "An update added \(count) Allow rules that are off until you turn them on.")
            ) {
                Button("Select") { model.show(Set(item.pendingRuleIDs)) }
                Button(count == 1 ? "Turn On" : "Turn On All") {
                    model.runSubscription { await $0.approvePending(item.id) }
                }
                .disabled(ConfigurationLock.shared.isLocked)
            }
        } else if let failure = item.lastFailure {
            RiftMessageBar(message: failure, kind: .problem) {
                Button("Try Again") { model.runSubscription { await $0.refresh(item.id) } }
                    .disabled(RuleGroupSubscriptions.shared.refreshing.contains(item.id))
            }
        }
    }
}

/// A subscribed group's settings, in the More menu.
struct RuleGroupSubscriptionMenu: View {
    let groupID: UUID
    let model: RulesWorkspaceController
    private var subscriptions: RuleGroupSubscriptions { .shared }

    var body: some View {
        if let item = subscriptions.items[groupID] {
            Section("Updates from \(BlocklistSubscriptionAddress.host(of: item.url))") {
                Button("Update Now") { model.runSubscription { await $0.refresh(groupID) } }
                    .disabled(subscriptions.refreshing.contains(groupID))
                Picker("Check for Updates", selection: Binding(
                    get: { item.effectiveInterval },
                    set: { subscriptions.setInterval($0, for: groupID) }
                )) {
                    ForEach(BlocklistUpdateInterval.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .disabled(ConfigurationLock.shared.isLocked)
                Toggle("Keep New Allow Rules Off", isOn: Binding(
                    get: { item.holdsNewAllowRules },
                    set: { subscriptions.setHoldsNewAllowRules($0, for: groupID) }
                ))
                .disabled(ConfigurationLock.shared.isLocked)
            }
        }
    }
}

extension RulesWorkspaceController {
    /// The subscription of the group selected in the sidebar, if it has one.
    var subscription: RuleGroupSubscription? {
        guard case .group(let id) = sidebarSelection else { return nil }
        return RuleGroupSubscriptions.shared.items[id]
    }

    /// Runs a subscription command, then loads the rules it may have changed.
    func runSubscription(_ command: @escaping @MainActor (RuleGroupSubscriptions) async -> String) {
        Task {
            let result = await command(.shared)
            await reload()
            controlPlane.actionResults.post(result)
        }
    }
}
