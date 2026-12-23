import RiftControl
import RiftCore
import SwiftUI

/// Turns a rule on or off. In a selected row it does the same for the whole
/// selection.
struct RuleEnabledCell: View {
    let row: RuleListRow
    let model: RulesWorkspaceController

    var body: some View {
        Toggle(isOn: Binding(
            get: { model.isEnabled(row) },
            set: { model.setEnabled($0, model.target(row)) }
        )) {
            Text("On")
        }
        .labelsHidden()
        .toggleStyle(.checkbox)
        // The rules can load again while the mouse button is down. A new
        // checkbox for another rule can't take the click meant for this one.
        .id(row.id)
        .disabled(!row.isEditable)
        .help(help)
        .accessibilityLabel("On")
    }

    private var help: String {
        if row.isEditable { return "" }
        if case .blocklist = row.rule.source { return String(localized: "Turn this blocklist on or off in the sidebar.") }
        return String(localized: "This rule is protected and can’t be turned off.")
    }
}

struct RuleAppCell: View {
    let row: RuleListRow
    let model: RulesWorkspaceController

    var body: some View {
        HStack(spacing: 6) {
            if let application = row.application {
                ApplicationIdentityIcon(
                    identity: application, fallbackSystemName: "app.dashed", size: 16, artworkStore: model.artworkStore
                )
                // A cell shows another app after sorting. A new icon starts
                // with the cached picture instead of the last app's.
                .id(application)
            } else {
                Image(systemName: "square.grid.2x2")
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            }
            Text(row.appName).lineLimit(1)
        }
        .help(row.appDetail.map { "\(row.appName)\n\($0)" } ?? row.appName)
        .accessibilityElement(children: .combine)
        .accessibilityActions { RuleRowActions(row: row, model: model) }
    }
}

struct RuleServerCell: View {
    let row: RuleListRow

    var body: some View {
        Group {
            if row.blocklistServers != nil, row.serverNameLength > 0 {
                // Half a number would be wrong, so the count shows whole or not at all.
                ViewThatFits(in: .horizontal) {
                    Text(row.server)
                    Text(row.server.prefix(row.serverNameLength))
                }
            } else {
                rule
            }
        }
        .lineLimit(1)
        .help(row.serverDetail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.server)
    }

    /// The registered domain is at the end of a name, so a name is cut at the
    /// start. What follows it, like “and subdomains”, gives way first.
    private var rule: some View {
        HStack(spacing: 0) {
            if row.serverNameLength > 0 {
                Text(row.server.prefix(row.serverNameLength)).truncationMode(.head).layoutPriority(1)
            }
            if row.serverNameLength < row.server.count {
                // Wide enough for “…”, so it never ends in half a letter.
                Text(row.server.dropFirst(row.serverNameLength)).truncationMode(.tail).frame(minWidth: 14, alignment: .leading)
            }
        }
    }
}

/// Reads the clock only for a rule that ends, so other rows never update.
struct RuleStatusCell: View {
    let row: RuleListRow
    let model: RulesWorkspaceController

    var body: some View {
        if let end = row.rule.expiresAt {
            Text(RulePlainLanguage.status(row, now: model.now))
                .lineLimit(1)
                .help(end.formatted(date: .complete, time: .shortened))
        } else {
            Text(row.value.effectiveState.label).lineLimit(1)
        }
    }
}

/// A date, such as “Yesterday”, or the time if it's today.
struct RuleDateCell: View {
    let date: Date?
    /// What to show without a date. Nil when it isn't known.
    let missing: String?

    @MainActor private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    var body: some View {
        if let date {
            Text(Calendar.current.isDateInToday(date)
                ? date.formatted(date: .omitted, time: .shortened) : Self.formatter.string(from: date))
                .lineLimit(1)
                .help(date.formatted(date: .complete, time: .shortened))
        } else {
            RuleOptionalText(text: missing, missing: String(localized: "Unknown"))
        }
    }
}

/// A dash when there's nothing to show, with words for VoiceOver.
struct RuleOptionalText: View {
    let text: String?
    let missing: String

    var body: some View {
        if let text {
            Text(text).lineLimit(1)
        } else {
            Text("—").foregroundStyle(.secondary).accessibilityLabel(missing)
        }
    }
}

func applicationIdentity(_ condition: ProcessCondition) -> ProcessIdentity? {
    switch condition {
    case .exact(let identity): identity
    case .appViaHelper(let app, _): app
    case .anyProcess: nil
    }
}

extension Collection {
    var only: Element? { count == 1 ? first : nil }
}
