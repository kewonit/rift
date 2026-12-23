import RiftControl
import SwiftUI

/// What the sidebar offers the File menu.
struct RuleOrganizationActions {
    let newProfile: () -> Void
    let newGroup: () -> Void
    let addMacOSServicesGroup: () -> Void
    let importBlocklist: () -> Void
}

/// What the Rules page offers the File menu.
struct RulePageActions {
    let newRule: () -> Void
    let importRules: () -> Void
    /// Nil when no selected rule can be exported.
    let exportRules: (() -> Void)?
    let subscribe: () -> Void
}

private struct RuleOrganizationActionsKey: FocusedValueKey {
    typealias Value = RuleOrganizationActions
}

private struct RulePageActionsKey: FocusedValueKey {
    typealias Value = RulePageActions
}

extension FocusedValues {
    var organizeRules: RuleOrganizationActions? {
        get { self[RuleOrganizationActionsKey.self] }
        set { self[RuleOrganizationActionsKey.self] = newValue }
    }

    var rulePage: RulePageActions? {
        get { self[RulePageActionsKey.self] }
        set { self[RulePageActionsKey.self] = newValue }
    }
}

/// Creating and importing rules, profiles, groups and blocklists.
struct RuleFileCommands: Commands {
    @FocusedValue(\.organizeRules) private var organize
    @FocusedValue(\.rulePage) private var page

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Rule…") { page?.newRule() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(page == nil)
            Button("New Profile…") { organize?.newProfile() }.disabled(organize == nil)
            Button("New Group…") { organize?.newGroup() }.disabled(organize == nil)
            Button("Add macOS Services Group") { organize?.addMacOSServicesGroup() }
                .help("Adds a group that lets Apple’s system services reach Apple’s servers")
                .disabled(organize == nil)
            Divider()
            Button("Import Rules…") { page?.importRules() }.disabled(page == nil)
            Button("Export Selected Rules…") { page?.exportRules?() }.disabled(page?.exportRules == nil)
            Button("Subscribe to Rule Group…") { page?.subscribe() }.disabled(page == nil)
            Button("Import Blocklist…") { organize?.importBlocklist() }.disabled(organize == nil)
        }
    }
}

/// Undo for rule changes, from anywhere in the app. It keeps its own shortcut
/// because the standard Undo belongs to text fields, such as a rule's note.
struct RuleWorkspaceCommands: Commands {
    let session: AppSession

    var body: some Commands {
        CommandGroup(after: .undoRedo) {
            Divider()
            Button(canUndo ? session.controlPlane.ruleChanges.title : String(localized: "Undo Rule Change")) {
                session.undoRuleChange()
            }
            .keyboardShortcut("z", modifiers: [.command, .option])
            .disabled(!canUndo)
            Button(canRedo ? session.controlPlane.ruleChanges.title : String(localized: "Redo Rule Change")) {
                session.undoRuleChange()
            }
            .keyboardShortcut("z", modifiers: [.command, .option, .shift])
            .disabled(!canRedo)
        }
    }

    private var canUndo: Bool {
        session.controlPlane.canUndoRuleChange && !session.controlPlane.ruleChanges.isRedo
    }

    private var canRedo: Bool {
        session.controlPlane.canUndoRuleChange && session.controlPlane.ruleChanges.isRedo
    }
}
