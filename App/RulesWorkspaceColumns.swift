import AppKit
import RiftControl
import SwiftUI

/// A place in the table. The table knows rows by their place and each cell
/// looks up which rule is there, so sorting 5,000 rules only draws the visible
/// cells again. If the table followed the rules themselves, it would move
/// thousands of rows one by one, which takes seconds.
struct RulePlace: Identifiable {
    let id: Int
}

/// A header's part in the order of the list. `RuleListQuery` does the sorting.
struct RuleColumnSort: SortComparator {
    let key: RuleListSort.Key
    var order: SortOrder

    init(_ key: RuleListSort.Key, order: SortOrder = .forward) {
        self.key = key
        self.order = order
    }

    func compare(_ lhs: RulePlace, _ rhs: RulePlace) -> ComparisonResult { .orderedSame }
}

private struct RuleCell<Content: View>: View {
    let place: RulePlace
    let model: RulesWorkspaceController
    @ViewBuilder let content: (RuleListRow) -> Content

    var body: some View {
        if let row = model.row(at: place.id) { content(row) }
    }
}

extension RulesWorkspaceTable {
    /// Room for the checkbox, or for the title where it's a longer word.
    private static let onColumnWidth = max(28, width(
        of: [String(localized: "On")], font: .systemFont(ofSize: 11, weight: .semibold)
    ) + 8)

    /// Room for every action in the app's language, so none is cut short.
    private static let actionColumnWidth = max(48, width(
        of: RuleRowViewValue.actionLabels, font: .systemFont(ofSize: NSFont.systemFontSize)
    ) + 4)

    private static func width(of words: [String], font: NSFont) -> CGFloat {
        words.map { ($0 as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }.max() ?? 0
    }

    @TableColumnBuilder<RulePlace, RuleColumnSort>
    var mainColumns: some TableColumnContent<RulePlace, RuleColumnSort> {
        TableColumn("On", sortUsing: RuleColumnSort(.enabled)) { place in
            RuleCell(place: place, model: model) { row in
                RuleEnabledCell(row: row, model: model)
            }
        }
        .width(Self.onColumnWidth)
        .customizationID("on")
        .disabledCustomizationBehavior(.visibility)
        TableColumn("App", sortUsing: RuleColumnSort(.app)) { place in
            RuleCell(place: place, model: model) { row in
                RuleAppCell(row: row, model: model)
            }
        }
        .width(min: 88, ideal: 180)
        .customizationID("app")
        .disabledCustomizationBehavior(.visibility)
        TableColumn("Action", sortUsing: RuleColumnSort(.action)) { place in
            RuleCell(place: place, model: model) { row in
                Text(row.value.actionLabel).lineLimit(1)
            }
        }
        .width(min: Self.actionColumnWidth, ideal: Self.actionColumnWidth + 12, max: Self.actionColumnWidth + 42)
        .customizationID("action")
        TableColumn("Server", sortUsing: RuleColumnSort(.server)) { place in
            RuleCell(place: place, model: model) { row in
                RuleServerCell(row: row)
            }
        }
        .width(min: 126, ideal: 320)
        .customizationID("server")
        TableColumn("Status", sortUsing: RuleColumnSort(.status)) { place in
            RuleCell(place: place, model: model) { row in
                RuleStatusCell(row: row, model: model)
            }
        }
        .width(min: 120, ideal: 130, max: 180)
        .customizationID("status")
    }

    /// Hidden until the person adds them by right-clicking the header.
    @TableColumnBuilder<RulePlace, RuleColumnSort>
    var optionalColumns: some TableColumnContent<RulePlace, RuleColumnSort> {
        TableColumn("Port", sortUsing: RuleColumnSort(.port)) { place in
            RuleCell(place: place, model: model) { row in
                Text(row.port).monospacedDigit().lineLimit(1)
            }
        }
        .width(min: 44, ideal: 60)
        .customizationID("port")
        .defaultVisibility(.hidden)
        TableColumn("Profile", sortUsing: RuleColumnSort(.profile)) { place in
            RuleCell(place: place, model: model) { row in
                Text(row.profile ?? String(localized: "All", comment: "A rule that applies in every profile")).lineLimit(1)
            }
        }
        .width(min: 60, ideal: 90)
        .customizationID("profile")
        .defaultVisibility(.hidden)
        TableColumn("Group", sortUsing: RuleColumnSort(.group)) { place in
            RuleCell(place: place, model: model) { row in
                RuleOptionalText(text: row.group, missing: String(localized: "No group"))
            }
        }
        .width(min: 76, ideal: 100)
        .customizationID("group")
        .defaultVisibility(.hidden)
        TableColumn("Source", sortUsing: RuleColumnSort(.source)) { place in
            RuleCell(place: place, model: model) { row in
                Text(row.source).lineLimit(1)
            }
        }
        .width(min: 56, ideal: 72)
        .customizationID("source")
        .defaultVisibility(.hidden)
        TableColumn("Times Used", sortUsing: RuleColumnSort(.timesUsed, order: .reverse)) { place in
            RuleCell(place: place, model: model) { row in
                RuleOptionalText(text: row.timesUsed, missing: String(localized: "Unknown"))
                    .monospacedDigit()
                    .help(row.value.usage.coverage == .complete ? "" : String(localized: "At least this many. Some history is missing."))
            }
        }
        .width(min: 76, ideal: 80)
        .alignment(.trailing)
        .customizationID("timesUsed")
        .defaultVisibility(.hidden)
        TableColumn("Last Used", sortUsing: RuleColumnSort(.lastUsed, order: .reverse)) { place in
            RuleCell(place: place, model: model) { row in
                RuleDateCell(
                    date: row.value.usage.lastUsedAt,
                    missing: row.value.usage.coverage == .complete ? String(localized: "Never") : nil
                )
            }
        }
        .width(min: 84, ideal: 110)
        .customizationID("lastUsed")
        .defaultVisibility(.hidden)
        TableColumn("Expires", sortUsing: RuleColumnSort(.expires)) { place in
            RuleCell(place: place, model: model) { row in
                RuleDateCell(date: row.rule.expiresAt, missing: String(localized: "Never"))
            }
        }
        .width(min: 84, ideal: 110)
        .customizationID("expires")
        .defaultVisibility(.hidden)
    }

    static let optionalColumnIDs = ["port", "profile", "group", "source", "timesUsed", "lastUsed", "expires"]
}
