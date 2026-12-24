import Foundation
import RiftCore

/// What someone picked when editing several rules at once. Every choice starts
/// at no change, so only what's picked is touched.
public struct RuleBulkEditFields: Sendable, Equatable {
    public enum Action: Sendable, CaseIterable { case unchanged, allow, block, ask }
    public enum Port: Sendable, CaseIterable { case unchanged, any, these }
    public enum Transport: Sendable, CaseIterable { case unchanged, any, tcp, udp }
    public enum Note: Sendable, CaseIterable { case unchanged, replace }

    public var action = Action.unchanged
    public var port = Port.unchanged
    /// Read only when `port` is `these`.
    public var ports = ""
    public var transport = Transport.unchanged
    public var note = Note.unchanged
    /// Read only when `note` is `replace`.
    public var newNote = ""

    public init() {}

    /// The change to make, which is empty when nothing is picked. It throws
    /// the first problem, in the order of the fields.
    public func edit(
        for rules: [Rule], filterSupportsExtendedRules: Bool
    ) throws(RuleEditorProblem) -> RuleBulkEdit {
        var edit = RuleBulkEdit()
        edit.action = switch action {
        case .unchanged: nil
        case .allow: .filter(.allow)
        case .block: .filter(.deny)
        case .ask: .filter(.ask)
        }
        if let action = edit.action, action != .filter(.allow), rules.contains(where: { $0.priority == .elevatedUser }) {
            throw .exceptionOnlyAllows
        }
        switch port {
        case .unchanged: break
        case .any: edit.port = .any
        case .these:
            let range = try RuleEditorProblem.portRange(ports)
            guard !range.isList || filterSupportsExtendedRules else { throw .portListNeedsFilter }
            edit.port = .range(range)
        }
        edit.transport = switch transport {
        case .unchanged: nil
        case .any: .anySupportedProtocol
        case .tcp: .tcp
        case .udp: .udp
        }
        if note == .replace {
            let text = newNote.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.unicodeScalars.count <= PolicyLimits.maximumNotesScalars else { throw .noteTooLong }
            edit.note = text
        }
        return edit
    }
}
