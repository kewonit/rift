import RiftControl
import RiftCore
import SwiftUI

/// Adds or edits a profile or a group.
struct RuleDefinitionEditorSheet: View {
    let editor: RuleDefinitionEditor
    let save: @MainActor (String, String, OperationMode?) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var note: String
    @State private var mode: OperationMode?
    @State private var isSaving = false
    @State private var saveProblem: String?

    init(
        editor: RuleDefinitionEditor,
        save: @escaping @MainActor (String, String, OperationMode?) async -> Bool
    ) {
        self.editor = editor
        self.save = save
        switch editor {
        case .newProfile, .newGroup:
            _name = State(initialValue: "")
            _note = State(initialValue: "")
            _mode = State(initialValue: nil)
        case .profile(let profile):
            _name = State(initialValue: profile.name)
            _note = State(initialValue: "")
            _mode = State(initialValue: profile.operationModeOverride)
        case .group(let group):
            _name = State(initialValue: group.name)
            _note = State(initialValue: group.note)
            _mode = State(initialValue: nil)
        }
    }

    var body: some View {
        RuleSheet(
            title: title,
            confirmTitle: isNew ? String(localized: "Create") : String(localized: "Save"),
            disabledReason: nameProblem ?? noteProblem,
            isWorking: isSaving,
            width: 380,
            confirm: submit,
            cancel: { dismiss() }
        ) {
            TextField("Name:", text: $name)
            if let nameProblem, !trimmedName.isEmpty { RuleProblemLabel(nameProblem) }
            if hasNote {
                TextField("Note:", text: $note, axis: .vertical)
                    .lineLimit(3...6)
                if let noteProblem { RuleProblemLabel(noteProblem) }
            }
            if case .profile = editor {
                Picker("Mode:", selection: $mode) {
                    Text("Use Default Mode").tag(OperationMode?.none)
                    Divider()
                    ForEach(OperationMode.choices, id: \.self) { Text($0.displayName).tag(Optional($0)) }
                }
            }
        } footer: {
            if let saveProblem { RuleProblemLabel(saveProblem) }
        }
        .onChange(of: [name, note]) { saveProblem = nil }
    }

    private var title: String {
        switch editor {
        case .newProfile: String(localized: "New Profile")
        case .profile: String(localized: "Edit Profile")
        case .newGroup: String(localized: "New Group")
        case .group: String(localized: "Edit Group")
        }
    }

    private var isNew: Bool {
        switch editor {
        case .newProfile, .newGroup: true
        case .profile, .group: false
        }
    }

    /// A new group is saved with only a name. Its note can be added later.
    private var hasNote: Bool {
        if case .group = editor { true } else { false }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameProblem: String? {
        do {
            _ = try PolicyDefinitionValidator.name(name)
            return nil
        } catch PolicyDefinitionError.emptyName {
            return String(localized: "Enter a name.")
        } catch {
            return String(localized: "Use a shorter name.")
        }
    }

    private var noteProblem: String? {
        guard hasNote, (try? PolicyDefinitionValidator.note(note)) == nil else { return nil }
        return RuleEditorProblem.noteTooLong.message
    }

    private func submit() {
        isSaving = true
        Task { @MainActor in
            if await save(name, note, mode) {
                dismiss()
            } else {
                saveProblem = String(localized: "The change wasn’t saved. The name may already be in use.")
            }
            isSaving = false
        }
    }
}

/// Names a blocklist, then reads it from a file.
struct RuleBlocklistImportSheet: View {
    @Bindable var model: RulesWorkspaceController
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isImporting = false
    @State private var problem: String?

    var body: some View {
        RuleSheet(
            title: String(localized: "Import Blocklist"),
            confirmTitle: String(localized: "Choose File…"),
            disabledReason: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(localized: "Enter a name.") : nil,
            isWorking: isImporting,
            width: 380,
            confirm: chooseFile,
            cancel: { dismiss() }
        ) {
            TextField("Name:", text: $name)
        } footer: {
            if let problem {
                RuleProblemLabel(problem)
            } else {
                Text("Choose a hosts file, or a list of domains or IP addresses.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chooseFile() {
        isImporting = true
        problem = nil
        Task { @MainActor in
            do {
                guard let data = try await ArchiveFileAccess.open(
                    maximumBytes: BlocklistParser.maximumBytes
                ) else {
                    isImporting = false
                    return
                }
                if await model.importBlocklist(data: data, name: name) {
                    dismiss()
                } else {
                    problem = String(localized: "Rift couldn’t import this file. Your blocklists haven’t changed.")
                }
            } catch {
                problem = String(localized: "Rift couldn’t read this file.")
            }
            isImporting = false
        }
    }
}
