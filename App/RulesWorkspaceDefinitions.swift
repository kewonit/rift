import RiftControl
import RiftCore
import Foundation

extension RulesWorkspaceController {
    func impact(for selection: RulesSidebarSelection) -> RuleDefinitionImpact {
        let assigned = allRules.filter { selection.includes($0) }
        return RuleDefinitionImpact(
            totalRules: assigned.count,
            protectedRules: assigned.count {
                $0.flags.contains(.protected) || $0.flags.contains(.sourceManaged)
            }
        )
    }

    func createProfile(name: String) async -> Bool {
        await definitionCommand(String(localized: "Couldn’t create the profile.")) { controller, _ in
            try await controller.createProfile(name: name)
        }
    }

    func updateProfile(
        _ id: UUID,
        name: String,
        operationModeOverride: OperationMode?
    ) async -> Bool {
        await definitionCommand(String(localized: "Couldn’t change the profile.")) { controller, _ in
            try await controller.updateProfile(
                id,
                name: name,
                operationModeOverride: .some(operationModeOverride)
            )
        }
    }

    func activateProfile(_ id: UUID?) async {
        _ = await definitionCommand(String(localized: "Couldn’t switch profiles. Try again.")) { controller, _ in
            try await controller.activateProfile(id)
        }
    }

    func removeProfile(_ id: UUID, deletingRules: Bool) async {
        _ = await definitionCommand(
            String(localized: "Couldn’t remove the profile. It may contain protected or blocklist rules.")
        ) { controller, _ in
            try await controller.removeProfile(id, deletingRules: deletingRules)
        }
    }

    func addMacOSServicesGroup() async {
        _ = await definitionCommand(String(localized: "Couldn’t add the macOS Services group. You may already have a group with that name.")) { controller, _ in
            try await controller.addMacOSServicesGroup()
        }
    }

    func createGroup(name: String) async -> Bool {
        await definitionCommand(String(localized: "Couldn’t create the group.")) { controller, _ in
            try await controller.createLocalGroup(name: name)
        }
    }

    func updateGroup(_ id: UUID, name: String, note: String) async -> Bool {
        await definitionCommand(String(localized: "Couldn’t change the group.")) { controller, _ in
            try await controller.updateLocalGroup(id, name: name, note: note)
        }
    }

    func setGroup(_ id: UUID, enabled: Bool) async {
        _ = await definitionCommand(String(localized: "Couldn’t turn the group on or off.")) { controller, _ in
            try await controller.setLocalGroup(id, enabled: enabled)
        }
    }

    func removeGroup(_ id: UUID, deletingRules: Bool) async {
        let removed = await definitionCommand(
            String(localized: "Couldn’t remove the group. It may contain protected or blocklist rules.")
        ) { controller, _ in
            try await controller.removeLocalGroup(id, deletingRules: deletingRules)
        }
        // A removed group stops updating from its subscription.
        if removed { RuleGroupSubscriptions.shared.forget(id) }
    }

    func setBlocklist(_ id: UUID, enabled: Bool) async {
        _ = await definitionCommand(String(localized: "Couldn’t turn the blocklist on or off.")) { controller, _ in
            try await controller.setBlocklist(id, enabled: enabled)
        }
    }

    func removeBlocklist(_ id: UUID) async {
        _ = await definitionCommand(String(localized: "Couldn’t remove the blocklist.")) { controller, _ in
            try await controller.removeBlocklist(id)
        }
    }

    func importBlocklist(data: Data, name: String) async -> Bool {
        await definitionCommand(
            String(localized: "Couldn’t import the blocklist. Your rules haven’t changed.")
        ) { controller, _ in
            try await controller.importBlocklist(data: data, name: name)
        }
    }
}

// MARK: Importing and exporting

extension RulesWorkspaceController {
    /// Whether any of the rules can go in a file. Rift manages the others.
    func canExport(_ ids: Set<UUID>) -> Bool {
        rows(ids).contains { ConfigurationArchiveCodec.isShareable($0.rule) }
    }

    func export(_ ids: Set<UUID>) async {
        let count = rows(ids).count { ConfigurationArchiveCodec.isShareable($0.rule) }
        guard count > 0 else { return }
        do {
            let data = try await controlPlane.ruleSetArchiveData(ids)
            try await ArchiveFileAccess.save(
                data: data, suggestedName: count == 1 ? String(localized: "Rift Rule.json") : String(localized: "Rift Rules.json")
            )
        } catch {
            report(ArchiveFileAccess.message(for: error, fallback: String(localized: "The rules couldn’t be exported.")))
        }
    }

    /// Writes the rules as a `.lsrules` file other firewalls read, and says
    /// how many the format couldn't hold.
    func exportAsLSRules(_ ids: Set<UUID>) async {
        do {
            let export = try await controlPlane.lsrulesExport(ids)
            let name = export.exported == 1 ? String(localized: "Rift Rule.lsrules") : String(localized: "Rift Rules.lsrules")
            if try await ArchiveFileAccess.save(data: export.data, suggestedName: name) {
                controlPlane.actionResults.post(export.summary)
            }
        } catch LSRulesWriter.ExportError.nothingToExport {
            report(String(localized: "Nothing to export. The .lsrules format can’t express the selected rules, such as temporary rules, rules for one profile, or rules for system processes."))
        } catch {
            report(ArchiveFileAccess.message(for: error, fallback: String(localized: "The rules couldn’t be exported.")))
        }
    }

    func chooseRulesToImport() async {
        do {
            guard let data = try await ArchiveFileAccess.open() else { return }
            let pending = try await controlPlane.previewRuleImport(data)
            guard !pending.plan.rules.isEmpty else {
                report(String(localized: "Nothing to import. \(pending.summary)"))
                return
            }
            pendingImport = pending
        } catch {
            report(ArchiveFileAccess.message(
                for: error,
                fallback: String(localized: "Rift couldn’t read this file. Choose rules exported from Rift, or a .lsrules rule file.")
            ))
        }
    }

    /// Takes the pending import at once: closing the dialog clears it before
    /// a task would run.
    func confirmImport() {
        guard let pending = pendingImport else { return }
        pendingImport = nil
        Task {
            do {
                let (result, added) = try await controlPlane.importRules(pending.payload)
                if await focusRuleIDsAfterReload(added) == .loadFailed { await reload() }
                present(result)
            } catch {
                await reload()
                report(ConfigurationLock.message(for: error)
                    ?? String(localized: "The rules weren’t imported. Your rules may have changed, so check them and try again."))
            }
        }
    }
}

struct RuleDefinitionImpact: Equatable {
    let totalRules: Int
    let protectedRules: Int

    var eligibleRules: Int { totalRules - protectedRules }
}

/// The question asked before rules are deleted.
struct RuleDeletion {
    let ids: Set<UUID>
    let title: String
    let button: String
    let message: String

    init(rows: [RuleListRow], skipped: Int) {
        ids = Set(rows.map(\.id))
        var sentences: [String] = []
        if let row = rows.only {
            let app = row.application == nil ? RulePlainLanguage.application(.anyProcess) { _ in "" } : row.appName
            title = String(localized: "Delete the rule for \(app)?")
            button = String(localized: "Delete Rule")
            sentences.append(RulePlainLanguage.sentence(row.rule, application: app))
        } else {
            title = String(localized: "Delete \(rows.count) rules?")
            button = String(localized: "Delete \(rows.count) Rules")
        }
        if skipped > 0 { sentences.append(String(localized: "\(skipped) protected or blocklist rules will be skipped.")) }
        sentences.append(String(localized: "This only affects new connections and ones waiting for a decision."))
        message = sentences.joined(separator: " ")
    }
}
