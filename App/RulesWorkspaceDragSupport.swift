import RiftControl
import RiftCore
import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct RuleWorkspaceDragPayload: Hashable, Sendable {
    let token: UUID

    func itemProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        let data = Data(token.uuidString.utf8)
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.riftRuleWorkspaceDragToken.identifier,
            visibility: .ownProcess
        ) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    /// Reads the token of a drag. Every row of one drag carries the same
    /// token, so the first item says which rules are being dragged.
    @MainActor
    static func load(from providers: [NSItemProvider], then use: @escaping @MainActor (Self?) -> Void) -> Bool {
        let type = UTType.riftRuleWorkspaceDragToken.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type) }) else { return false }
        _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            let token = data.flatMap { String(data: $0, encoding: .utf8) }.flatMap(UUID.init(uuidString:))
            Task { @MainActor in use(token.map(Self.init(token:))) }
        }
        return true
    }
}

@MainActor
final class RuleWorkspaceDragRegistry {
    private struct Entry {
        let ruleIDs: Set<UUID>
        let generation: UInt64
        let expiresAt: Date
    }

    static let shared = RuleWorkspaceDragRegistry()
    private var entries: [UUID: Entry] = [:]
    private var latest: UUID?
    private let lifetime: TimeInterval = 120
    private let maximumEntries = 32

    /// A token for the rules being dragged. The table asks once for each row
    /// of a drag, and they all get the same token.
    func issue(ruleIDs: Set<UUID>, generation: UInt64, now: Date = Date())
        -> RuleWorkspaceDragPayload {
        if let latest, let entry = entries[latest], entry.expiresAt > now,
           entry.generation == generation, entry.ruleIDs == ruleIDs {
            return RuleWorkspaceDragPayload(token: latest)
        }
        purge(now: now)
        if entries.count >= maximumEntries,
           let oldest = entries.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            entries.removeValue(forKey: oldest)
        }
        let token = UUID()
        entries[token] = Entry(
            ruleIDs: ruleIDs,
            generation: generation,
            expiresAt: now.addingTimeInterval(lifetime)
        )
        latest = token
        return RuleWorkspaceDragPayload(token: token)
    }

    func consume(_ payload: RuleWorkspaceDragPayload, generation: UInt64, now: Date = Date()) -> Set<UUID>? {
        purge(now: now)
        guard let entry = entries.removeValue(forKey: payload.token), entry.generation == generation,
              !entry.ruleIDs.isEmpty else { return nil }
        return entry.ruleIDs
    }

    private func purge(now: Date) {
        entries = entries.filter { $0.value.expiresAt > now }
    }
}

struct RuleWorkspaceDropRequest: Identifiable {
    let id = UUID()
    let ruleIDs: Set<UUID>
    let target: RuleWorkspaceDropTarget
    let targetName: String
    let operation: RuleWorkspaceDropOperation
    let affectedCount: Int
    let skippedCount: Int
    let unchangedCount: Int
    let newRuleIDs: [UUID]

    var resultRuleIDs: Set<UUID> {
        operation == .copy ? Set(newRuleIDs) : ruleIDs
    }

    var title: String {
        operation == .copy
            ? String(localized: "Copy \(affectedCount) rules to “\(displayName)”?")
            : String(localized: "Move \(affectedCount) rules to “\(displayName)”?")
    }

    var actionTitle: String {
        operation == .copy
            ? String(localized: "Copy \(affectedCount) Rules")
            : String(localized: "Move \(affectedCount) Rules")
    }

    var message: String {
        let preservedScope = target.isGroup
            ? String(localized: "Their profiles won’t change.")
            : String(localized: "Their groups won’t change.")
        var parts = operation == .copy
            ? [String(localized: "The copies are saved as new rules."), preservedScope]
            : [preservedScope]
        if unchangedCount > 0 {
            parts.append(unchangedMessage)
        }
        if skippedCount > 0 {
            parts.append(skippedMessage)
        }
        parts.append(String(localized: "Open connections aren’t affected."))
        return parts.joined(separator: " ")
    }

    private var displayName: String {
        let sanitized = DisplaySanitizer.plainText(targetName)
        return sanitized.isEmpty ? (target.isGroup ? String(localized: "Group") : String(localized: "Profile")) : sanitized
    }
    private var unchangedMessage: String {
        String(localized: "\(unchangedCount) rules are already there and won’t change.")
    }
    private var skippedMessage: String {
        String(localized: "\(skippedCount) protected or blocklist rules will be skipped.")
    }
}

extension RulesWorkspaceController {
    /// What dragging `row` carries: the selection when the row is part of it.
    /// Nil when none of those rules can be moved.
    func dragItem(for row: RuleListRow) -> NSItemProvider? {
        let isSelected = selection.contains(row.id)
        guard row.isEditable || isSelected && selectedRows.contains(where: \.isEditable) else { return nil }
        return RuleWorkspaceDragRegistry.shared
            .issue(ruleIDs: isSelected ? selection : [row.id], generation: generation)
            .itemProvider()
    }

    /// What to ask before moving or copying dropped rules, or nil after
    /// saying why they can't be.
    func prepareRuleDrop(
        _ payload: RuleWorkspaceDragPayload?,
        target: RuleWorkspaceDropTarget,
        operation: RuleWorkspaceDropOperation
    ) -> RuleWorkspaceDropRequest? {
        guard let payload,
              let ruleIDs = RuleWorkspaceDragRegistry.shared.consume(payload, generation: generation) else {
            report(String(localized: "The selected rules changed. Try dragging them again."))
            return nil
        }
        do {
            let plan = try RuleWorkspaceDropPlan(
                rules: allRules, selectedRuleIDs: ruleIDs, target: target, operation: operation
            )
            return RuleWorkspaceDropRequest(
                ruleIDs: ruleIDs,
                target: target,
                targetName: name(of: target),
                operation: operation,
                affectedCount: plan.affectedRuleIDs.count,
                skippedCount: plan.skippedRuleIDs.count,
                unchangedCount: plan.unchangedRuleIDs.count,
                newRuleIDs: operation == .copy ? plan.affectedRuleIDs.map { _ in UUID() } : []
            )
        } catch RuleWorkspaceDropError.noEligibleRules {
            report(String(localized: "Protected and blocklist rules can’t be moved."))
        } catch RuleWorkspaceDropError.noChanges {
            report(String(localized: "These rules are already there."))
        } catch {
            report(String(localized: "The selected rules changed. Try dragging them again."))
        }
        return nil
    }

    func performRuleDrop(_ request: RuleWorkspaceDropRequest) async {
        let name = switch (request.operation == .copy, request.target.isGroup) {
        case (true, true): String(localized: "Copy Rules to Group")
        case (true, false): String(localized: "Copy Rules to Profile")
        case (false, true): String(localized: "Move Rules to Group")
        case (false, false): String(localized: "Move Rules to Profile")
        }
        let succeeded = await ruleCommand(name) {
            try await $0.applyRuleWorkspaceDrop(
                request.ruleIDs, target: request.target, operation: request.operation,
                newRuleIDs: request.newRuleIDs, expectedGeneration: $1
            )
        }
        if succeeded { selection = request.resultRuleIDs.intersection(rows.map(\.id)) }
    }

    private func name(of target: RuleWorkspaceDropTarget) -> String {
        switch target {
        case .localGroup(let id): groups.first { $0.id == id }?.name ?? String(localized: "Group")
        case .profile(let id): profiles.first { $0.id == id }?.name ?? String(localized: "Profile")
        }
    }
}

extension RuleWorkspaceDropTarget {
    var isGroup: Bool {
        if case .localGroup = self { return true }
        return false
    }
}

private extension UTType {
    static let riftRuleWorkspaceDragToken = UTType(
        exportedAs: "io.rift.firewall.rule-workspace-drag-token",
        conformingTo: .data
    )
}

private struct RuleWorkspaceDropTargetModifier: ViewModifier {
    @Bindable var model: RulesWorkspaceController
    let target: RuleWorkspaceDropTarget
    let selection: RulesSidebarSelection
    @Binding var pendingDrop: RuleWorkspaceDropRequest?
    @Binding var activeSelection: RulesSidebarSelection?
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let isTargeted = Binding(
            get: { activeSelection == selection },
            set: { active in
                if active {
                    activeSelection = selection
                } else if activeSelection == selection {
                    activeSelection = nil
                }
            }
        )
        content
            .listRowBackground(
                activeSelection == selection
                    ? Color.accentColor.opacity(contrast == .increased ? 0.32 : 0.14) : Color.clear
            )
            .help("Drop rules here to move them. Hold Option to copy them instead.")
            .onDrop(
                of: [.riftRuleWorkspaceDragToken],
                isTargeted: isTargeted
            ) { providers in
                // Read now: Option can be up again by the time the drag's data arrives.
                let operation: RuleWorkspaceDropOperation = NSEvent.modifierFlags.contains(.option) ? .copy : .move
                return RuleWorkspaceDragPayload.load(from: providers) { payload in
                    pendingDrop = model.prepareRuleDrop(payload, target: target, operation: operation)
                }
            }
    }
}

extension View {
    func ruleWorkspaceDropTarget(
        model: RulesWorkspaceController,
        target: RuleWorkspaceDropTarget,
        selection: RulesSidebarSelection,
        pendingDrop: Binding<RuleWorkspaceDropRequest?>,
        activeSelection: Binding<RulesSidebarSelection?>
    ) -> some View {
        modifier(RuleWorkspaceDropTargetModifier(
            model: model,
            target: target,
            selection: selection,
            pendingDrop: pendingDrop,
            activeSelection: activeSelection
        ))
    }
}
