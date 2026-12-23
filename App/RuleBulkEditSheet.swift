import RiftControl
import RiftCore
import SwiftUI

/// Edit Rules…: changes the same things on several rules at once.
struct RuleBulkEditSheet: View {
    let rules: [Rule]
    let save: (RuleBulkEdit) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.filterSupportsExtendedRules) private var filterSupportsExtendedRules
    @State private var fields = RuleBulkEditFields()
    @State private var saveProblem: String?
    @State private var saving = false

    var body: some View {
        RuleSheet(
            title: rules.count == 1 ? String(localized: "Edit 1 Rule") : String(localized: "Edit \(rules.count) Rules"),
            confirmTitle: String(localized: "Save"),
            disabledReason: disabledReason,
            isWorking: saving,
            width: 400,
            confirm: { Task { await submit() } },
            cancel: { dismiss() }
        ) {
            Picker("Action:", selection: $fields.action) {
                ForEach(RuleBulkEditFields.Action.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            message(.action)
            Picker("Port:", selection: $fields.port) {
                ForEach(RuleBulkEditFields.Port.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if fields.port == .these {
                TextField("Ports", text: $fields.ports, prompt: Text(verbatim: "80, 443, 8000-8080"))
                    .labelsHidden()
                if !fields.ports.isEmpty { message(.port) }
            }
            Picker("Protocol:", selection: $fields.transport) {
                ForEach(RuleBulkEditFields.Transport.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Note:", selection: $fields.note) {
                ForEach(RuleBulkEditFields.Note.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if fields.note == .replace {
                TextField("New note", text: $fields.newNote, prompt: Text("No note"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(1...4)
                message(.note)
            }
        } footer: {
            if let saveProblem { RuleProblemLabel(saveProblem) }
        }
        .onChange(of: fields) { saveProblem = nil }
    }

    private var result: Result<RuleBulkEdit, RuleEditorProblem> {
        Result { () throws(RuleEditorProblem) in
            try fields.edit(for: rules, filterSupportsExtendedRules: filterSupportsExtendedRules)
        }
    }

    private var disabledReason: String? {
        switch result {
        case .success(let edit): edit.isEmpty ? String(localized: "Choose something to change.") : nil
        case .failure(let problem): problem.message
        }
    }

    @ViewBuilder
    private func message(_ field: RuleEditorProblem.Field) -> some View {
        if case .failure(let problem) = result, problem.field == field { RuleProblemLabel(problem.message) }
    }

    private func submit() async {
        guard case .success(let edit) = result else { return }
        // Check every rule first, so nothing is saved if one can't change.
        guard (try? edit.applied(to: rules, ids: Set(rules.map(\.id)), now: Date())) != nil else {
            saveProblem = String(localized: "Nothing changed, because some of the selected rules can’t change this way.")
            return
        }
        saving = true
        defer { saving = false }
        if await save(edit) {
            dismiss()
        } else {
            saveProblem = String(localized: "The rules weren’t saved. They may have changed. Try again.")
        }
    }
}
