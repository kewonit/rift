import RiftControl
import RiftCore
import SwiftUI

/// Edit Rules…: changes the same things on several rules at once. Every
/// choice starts at No Change, so only what's picked is touched.
struct RuleBulkEditSheet: View {
    let rules: [Rule]
    let save: (RuleBulkEdit) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.filterSupportsExtendedRules) private var filterSupportsExtendedRules
    @State private var action: ActionChoice = .unchanged
    @State private var transport: ProtocolChoice = .unchanged
    @State private var port: PortChoice = .unchanged
    @State private var portText = ""
    @State private var noteChoice: NoteChoice = .unchanged
    @State private var note = ""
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
            Picker("Action:", selection: $action) {
                ForEach(ActionChoice.allCases) { Text($0.title).tag($0) }
            }
            if let actionProblem { RuleProblemLabel(actionProblem) }
            Picker("Port:", selection: $port) {
                ForEach(PortChoice.allCases) { Text($0.title).tag($0) }
            }
            if port == .specific {
                TextField("Ports", text: $portText, prompt: Text(verbatim: "80, 443, 8000-8080"))
                    .labelsHidden()
                if let portProblem, !portText.isEmpty { RuleProblemLabel(portProblem.message) }
            }
            Picker("Protocol:", selection: $transport) {
                ForEach(ProtocolChoice.allCases) { Text($0.title).tag($0) }
            }
            Picker("Note:", selection: $noteChoice) {
                ForEach(NoteChoice.allCases) { Text($0.title).tag($0) }
            }
            if noteChoice == .replace {
                TextField("New note", text: $note, prompt: Text("No note"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(1...4)
                if note.unicodeScalars.count > PolicyLimits.maximumNotesScalars {
                    RuleProblemLabel(RuleEditorProblem.noteTooLong.message)
                }
            }
        } footer: {
            if let saveProblem { RuleProblemLabel(saveProblem) }
        }
        .onChange(of: edit) { saveProblem = nil }
    }

    /// The change, once the port can be read.
    private var edit: RuleBulkEdit? {
        let portChange: RuleBulkEdit.PortChange?
        switch port {
        case .unchanged: portChange = nil
        case .any: portChange = .any
        case .specific:
            guard let ports = try? ports() else { return nil }
            portChange = .range(ports)
        }
        return RuleBulkEdit(
            action: action.value,
            transport: transport.value,
            port: portChange,
            note: noteChoice == .replace ? note.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        )
    }

    private var disabledReason: String? {
        if let portProblem { return portProblem.message }
        if let actionProblem { return actionProblem }
        if note.unicodeScalars.count > PolicyLimits.maximumNotesScalars { return RuleEditorProblem.noteTooLong.message }
        return edit?.isEmpty == false ? nil : String(localized: "Choose something to change.")
    }

    private var actionProblem: String? {
        guard let value = action.value, value != .filter(.allow),
              rules.contains(where: { $0.priority == .elevatedUser }) else { return nil }
        return String(localized: "A selected rule goes above blocklists, so it can only allow.")
    }

    private var portProblem: RuleEditorProblem? {
        guard port == .specific else { return nil }
        do throws(RuleEditorProblem) {
            _ = try ports()
            return nil
        } catch {
            return error
        }
    }

    private func ports() throws(RuleEditorProblem) -> PortRange {
        let ports: PortRange
        do {
            ports = try PortRange.parse(portText.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch PortRangeError.tooManyRanges {
            throw .tooManyPorts
        } catch {
            throw .invalidPort
        }
        guard !ports.isList || filterSupportsExtendedRules else { throw .portListNeedsFilter }
        return ports
    }

    private func submit() async {
        guard let edit else { return }
        // Check every rule first, so nothing is saved if one can't change.
        guard (try? edit.applied(to: rules, ids: Set(rules.map(\.id)), now: Date())) != nil else {
            saveProblem = String(localized: "Not every selected rule can change this way. Nothing was changed.")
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

    enum ActionChoice: String, CaseIterable, Identifiable {
        case unchanged = "No Change"
        case allow = "Allow"
        case deny = "Block"
        case ask = "Ask"
        var id: String { rawValue }
        var value: RuleAction? {
            switch self {
            case .unchanged: nil
            case .allow: .filter(.allow)
            case .deny: .filter(.deny)
            case .ask: .filter(.ask)
            }
        }
    }

    enum ProtocolChoice: String, CaseIterable, Identifiable {
        case unchanged = "No Change"
        case any = "TCP or UDP"
        case tcp = "TCP"
        case udp = "UDP"
        var id: String { rawValue }
        var value: ProtocolCondition? {
            switch self {
            case .unchanged: nil
            case .any: .anySupportedProtocol
            case .tcp: .tcp
            case .udp: .udp
            }
        }
    }

    enum PortChoice: String, CaseIterable, Identifiable {
        case unchanged = "No Change"
        case any = "Any Port"
        case specific = "Port or Range"
        var id: String { rawValue }
    }

    enum NoteChoice: String, CaseIterable, Identifiable {
        case unchanged = "No Change"
        case replace = "Replace"
        var id: String { rawValue }
    }
}
