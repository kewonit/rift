import RiftControl
import RiftCore
import SwiftUI

/// A rule someone is about to make from a connection.
struct MonitorRuleRequest: Identifiable {
    let id = UUID()
    let action: FilterAction
    let node: MonitorHierarchyNode
    let row: MonitorEventRow
    let options: [MonitorRuleBreadth]
    let application: String

    var host: String { DisplaySanitizer.plainText(ReviewQueue.destinationLabel(row)) }
    var domain: String? { MonitorRuleScope.domain(for: row)?.ascii }
    var port: UInt16? { row.event.flow.destinationEndpoint?.port }
    var verb: String { action == .deny ? String(localized: "Block") : String(localized: "Allow") }
    var title: String {
        action == .deny ? String(localized: "Block \(application)?") : String(localized: "Allow \(application)?")
    }
}

/// Asks what a rule made from a connection covers, and for how long.
struct RuleScopeChooser: View {
    let request: MonitorRuleRequest
    let confirm: (MonitorRuleBreadth, MonitorRuleDuration) -> Void
    let cancel: () -> Void
    @State private var breadth: MonitorRuleBreadth
    @State private var duration: MonitorRuleDuration = .always

    init(
        request: MonitorRuleRequest,
        confirm: @escaping (MonitorRuleBreadth, MonitorRuleDuration) -> Void,
        cancel: @escaping () -> Void
    ) {
        self.request = request
        self.confirm = confirm
        self.cancel = cancel
        _breadth = State(initialValue: request.options.first ?? .allDestinations)
    }

    var body: some View {
        RuleSheet(
            title: request.title,
            confirmTitle: request.verb,
            width: 400,
            confirm: { confirm(breadth, duration) },
            cancel: cancel
        ) {
            if options.count > 1 {
                Picker("Apply to:", selection: $breadth) {
                    ForEach(options) { Text(MonitorRuleScope.title($0, domain: request.domain)).tag($0) }
                }
                .help(MonitorRuleScope.limitation(breadth, row: request.row) ?? "")
            }
            Picker("Remember:", selection: $duration) {
                ForEach(MonitorRuleDuration.allCases.reversed()) { Text($0.title).tag($0) }
            }
        } footer: {
            Text(sentence)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The choices from the narrowest to the widest.
    private var options: [MonitorRuleBreadth] {
        [.exactConnection, .thisHost, .thisDomain, .allDestinations].filter(request.options.contains)
    }

    /// Describes the rule itself, so it can't say more or less than the rule does.
    private var sentence: String {
        guard let target = try? MonitorRuleScope.target(breadth, for: request.row) else { return "" }
        return RulePlainLanguage.sentence(
            action: .filter(request.action), application: application(target.process), destination: target.destination,
            transport: target.transport, port: target.port, direction: target.direction,
            duration: duration.phrase.map { .lasting($0) } ?? .always
        )
    }

    /// The app's name, and its helper when the rule covers only that.
    private func application(_ process: ProcessCondition) -> String {
        let app = applicationIdentity(process)
        return RulePlainLanguage.application(process) {
            $0 == app ? request.application : DisplaySanitizer.plainText(MonitorQuery.identityLabel($0))
        }
    }
}
