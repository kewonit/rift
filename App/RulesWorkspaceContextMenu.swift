import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// The menu of the rows under the pointer, or of the empty part of the table.
/// It has only the commands that apply to those rules.
struct RulesContextMenu: View {
    let ids: Set<UUID>
    let model: RulesWorkspaceController

    var body: some View {
        let rows = model.rows(ids)
        if rows.isEmpty {
            Button("Add Rule…") { model.isAdding = true }
            Button("Import Rules…") { Task { await model.chooseRulesToImport() } }
        } else {
            changes(rows.filter(\.isEditable))
            RuleAppCommands(rows: rows, model: model)
            if let row = rows.only {
                Button("Copy Details") { model.copyDetails(row) }
            }
            if model.canExport(ids) {
                Divider()
                RuleExportCommands(ids: ids, model: model)
            }
            if rows.contains(where: \.isEditable) {
                Divider()
                Button("Delete…", role: .destructive) { model.delete(ids) }
            }
        }
    }

    @ViewBuilder
    private func changes(_ rows: [RuleListRow]) -> some View {
        let ids = Set(rows.map(\.id))
        if !rows.isEmpty {
            Button(rows.count == 1 ? String(localized: "Edit…") : String(localized: "Edit \(rows.count) Rules…")) {
                model.edit(ids)
            }
            if let row = rows.only {
                Button("Duplicate") { Task { await model.duplicate(row.id) } }
            }
            if rows.contains(where: { !$0.rule.isEnabled }) {
                Button("Turn On") { model.setEnabled(true, ids) }
            }
            if rows.contains(where: \.rule.isEnabled) {
                Button("Turn Off") { model.setEnabled(false, ids) }
            }
            if rows.contains(where: \.canBeMadePermanent) {
                Button("Make Permanent") {
                    Task { await model.makePermanent(Set(rows.filter(\.canBeMadePermanent).map(\.id))) }
                }
            }
            if rows.contains(where: { $0.rule.reviewState == .unreviewed }) {
                Button("Mark as Reviewed") { Task { await model.markReviewed(true, ids) } }
            } else {
                Button("Mark as Needs Review") { Task { await model.markReviewed(false, ids) } }
            }
            Divider()
            Menu("Move to Group") {
                Button("No Group") { Task { await model.move(ids, toGroup: nil) } }
                Divider()
                ForEach(model.groups) { group in
                    Button(DisplaySanitizer.plainText(group.name)) { Task { await model.move(ids, toGroup: group.id) } }
                }
            }
            Menu("Move to Profile") {
                Button("All Profiles") { Task { await model.move(ids, toProfile: nil) } }
                Divider()
                ForEach(model.profiles) { profile in
                    Button(DisplaySanitizer.plainText(profile.name)) {
                        Task { await model.move(ids, toProfile: profile.id) }
                    }
                }
            }
            Divider()
        }
    }
}

struct RuleExportCommands: View {
    let ids: Set<UUID>
    let model: RulesWorkspaceController

    var body: some View {
        Button("Export…") { Task { await model.export(ids) } }
        Button("Export as .lsrules…") { Task { await model.exportAsLSRules(ids) } }
            .help("Saves the rules in the format other Mac firewalls import. Rules the format can’t express are left out.")
    }
}

/// Commands about the app, when every row is about the same one.
private struct RuleAppCommands: View {
    let rows: [RuleListRow]
    let model: RulesWorkspaceController
    @Environment(AppSession.self) private var session

    var body: some View {
        if let application = Set(rows.map(\.application)).only ?? nil {
            Button("Show Rules for This App") { model.showRules(for: application) }
            Button("Show on Map") {
                let name = MonitorQuery.identityLabel(application).replacingOccurrences(of: "\"", with: "")
                session.requestedMapSearch = "app:\"\(name)\""
                session.destination = .liveMap
            }
            Button("Show App in Finder") {
                Task {
                    guard await !model.artworkStore.revealApplication(for: application) else { return }
                    model.report(String(localized: "Rift couldn’t find exactly one installed copy of this app."))
                }
            }
        }
    }
}

/// A row's main commands for VoiceOver, so a rule can be changed without
/// opening its menu.
struct RuleRowActions: View {
    let row: RuleListRow
    let model: RulesWorkspaceController

    var body: some View {
        if row.isEditable {
            Button("Edit…") { model.edit([row.id]) }
            Button("Delete…") { model.delete([row.id]) }
        }
        if let application = row.application {
            Button("Show Rules for This App") { model.showRules(for: application) }
        }
    }
}

extension RulesWorkspaceController {
    func copyDetails(_ row: RuleListRow) {
        let names = RuleWorkspaceQueryContext(
            activeProfileID: activeProfileID,
            enabledLocalGroupIDs: Set(groups.filter(\.isEnabled).map(\.id)),
            localGroupNames: Dictionary(groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
            profileNames: Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
            blocklistNames: Dictionary(blocklists.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
            now: Date()
        )
        NSPasteboard.general.clearContents()
        let blocklist = RuleWorkspaceCopyDetails.text(
            forBlocklist: allRules.filter { row.ruleIDs.contains($0.id) }, context: names
        )
        let text = blocklist ?? RuleWorkspaceCopyDetails.text(for: row.rule, context: names)
        guard !NSPasteboard.general.setString(text, forType: .string) else { return }
        report(String(localized: "Rift couldn’t copy the rule details. Try again."))
    }
}
