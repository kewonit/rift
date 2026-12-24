import RiftCore
import Foundation

/// The words in the Rules table.
extension RulePlainLanguage {
    // MARK: App

    /// The app a rule is about and the helper that connects for it, if any.
    static func identities(_ process: ProcessCondition) -> [ProcessIdentity] {
        switch process {
        case .anyProcess: []
        case .exact(let identity): [identity]
        case .appViaHelper(let app, let helper): [app, helper]
        }
    }

    static func app(_ process: ProcessCondition, names: [ProcessIdentity: String]) -> String {
        let parts = identities(process).map { names[$0] ?? appName($0) }
        guard let app = parts.first else { return String(localized: "Any App", bundle: .module) }
        guard parts.count > 1 else { return app }
        return String(localized: "\(app) via \(parts[1])", bundle: .module,
                      comment: "An app, then the helper process that connects for it")
    }

    /// A name for each app, with something to tell apart two that share one.
    static func appNames(
        _ applications: Set<ProcessIdentity>, verified: [ProcessIdentity: String]
    ) -> [ProcessIdentity: String] {
        var names: [ProcessIdentity: String] = [:]
        let name = { (identity: ProcessIdentity) in verified[identity].map(withoutIsolates) ?? appName(identity) }
        for (name, sharing) in Dictionary(grouping: applications, by: name) {
            guard sharing.count > 1 else { names[sharing[0]] = name; continue }
            let signers = sharing.map(signer), codes = sharing.map(code)
            let differences = Set(signers).count == sharing.count ? signers : codes
            for (identity, difference) in zip(sharing, differences) { names[identity] = "\(name) (\(difference))" }
        }
        return names
    }

    /// The name to use until Rift has verified the app's own.
    private static func appName(_ identity: ProcessIdentity) -> String {
        guard case .unsigned(let path, _) = identity, let file = path.split(separator: "/").last else {
            return MonitorQuery.identityLabel(identity)
        }
        return String(localized: "\(String(file)) (unsigned)", bundle: .module, comment: "A program without a signature")
    }

    /// A verified name has marks around it that keep its text direction apart.
    /// They're added again once the name is part of a longer text.
    private static func withoutIsolates(_ name: String) -> String {
        name.trimmingCharacters(in: CharacterSet(charactersIn: "\u{2068}\u{2069}"))
    }

    private static func signer(_ identity: ProcessIdentity) -> String {
        switch identity {
        case .applePlatform: "Apple"
        case .developerID(let signed): signed.teamIdentifier ?? "Developer ID"
        case .appStore: "App Store"
        case .otherSigner, .adHoc, .unsigned: code(identity)
        }
    }

    private static func code(_ identity: ProcessIdentity) -> String {
        switch identity {
        case .applePlatform(let signed), .developerID(let signed), .appStore(let signed): signed.signingIdentifier
        case .otherSigner(let hash, _), .adHoc(let hash): "\(hash.description.prefix(12))…"
        case .unsigned(let path, _): path
        }
    }

    // MARK: Server

    /// The Server column: the first name or address, how many more there are,
    /// and whether the rule is about connections coming in.
    static func serverSummary(_ rule: Rule) -> String {
        let names = names(rule.destination)
        var text = server(rule)
        if names.count > 1, let first = names.first {
            let more = names.count - 1
            text = if case .domainSet = rule.destination {
                String(localized: "\(first), \(more) more, and subdomains", bundle: .module,
                       comment: "A domain, how many other domains, and every name under them")
            } else {
                String(localized: "\(first) and \(more) more", bundle: .module)
            }
        }
        guard rule.direction == .incoming else { return text }
        return String(localized: "\(text), incoming", bundle: .module,
                      comment: "The servers a rule covers, when it covers only connections they start")
    }

    /// The names in the Server column in full, one on each line.
    static func serverDetail(_ rule: Rule) -> String {
        let names = names(rule.destination), limit = 20
        guard names.count > 1 else { return serverSummary(rule) }
        var lines = Array(names.prefix(limit))
        if names.count > limit { lines.append(String(localized: "\(names.count - limit) more", bundle: .module)) }
        return lines.joined(separator: "\n")
    }

    /// A blocklist in the Server column: its name and how many servers it has.
    static func blocklist(_ name: String, servers: Int) -> String {
        String(localized: "\(name), \(serverCount(servers))", bundle: .module,
               comment: "A blocklist, then how many servers it has, like “Ads and Trackers, 1,240 servers”")
    }

    static func blocklistName(_ name: String?) -> String {
        name.map { DisplaySanitizer.plainText($0) } ?? String(localized: "Removed blocklist", bundle: .module)
    }

    /// “1,240 servers”.
    public static func serverCount(_ count: Int) -> String {
        count == 1 ? String(localized: "1 server", bundle: .module) : String(localized: "\(count) servers", bundle: .module)
    }

    static func names(_ destination: DestinationCondition) -> [String] {
        switch destination {
        case .ipSet(let values): values.map(\.description)
        case .exactHostnameSet(let values), .domainSet(let values): values.map(\.ascii)
        case .endpointClass, .anyEndpoint: []
        }
    }

    // MARK: Other columns

    /// One or two words, or when a temporary rule ends.
    public static func status(_ row: RuleListRow, now: Date) -> String {
        let state = row.state(at: now)
        guard state == .active, let end = row.rule.expiresAt else { return state.label }
        return ends(end, now: now)
    }

    /// “Ends in 42 minutes”. Minutes round up, so a rule never says that it
    /// ends in 0 minutes.
    static func ends(_ end: Date, now: Date, locale: Locale = .autoupdatingCurrent) -> String {
        let minutes = max(1, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        let time: DateComponents = switch minutes {
        case ..<60: DateComponents(minute: minutes)
        case ..<(36 * 60): DateComponents(hour: Int((Double(minutes) / 60).rounded()))
        default: DateComponents(day: Int((Double(minutes) / 1_440).rounded()))
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .numeric
        formatter.unitsStyle = .full
        return String(localized: "Ends \(formatter.localizedString(from: time))", bundle: .module,
                      comment: "When a temporary rule ends, such as “Ends in 42 minutes”")
    }

    static func port(_ port: PortRange?) -> String {
        port?.text(rangeSeparator: "–") ?? String(localized: "Any", bundle: .module, comment: "Any port")
    }

    static func source(_ rule: Rule) -> String {
        switch rule.source {
        case .manual: String(localized: "Manual", bundle: .module)
        case .imported: String(localized: "Imported", bundle: .module)
        case .blocklist: String(localized: "Blocklist", bundle: .module)
        case .feature: "Rift"
        }
    }

    /// Nil when Rift can't tell, because history was off or is incomplete.
    static func timesUsed(_ usage: RuleUsageValue) -> String? {
        let count = usage.lowerBoundCount.formatted()
        if usage.coverage == .complete { return count }
        return usage.lowerBoundCount == 0 ? nil : "≥\(count)"
    }

    /// “42 rules”, or “3 of 42 rules” when a filter or search hides some.
    public static func ruleCount(shown: Int, total: Int) -> String {
        guard shown != total else { return String(localized: "\(total) rules", bundle: .module) }
        guard total != 1 else { return String(localized: "\(shown) of 1 rule", bundle: .module) }
        return String(localized: "\(shown) of \(total) rules", bundle: .module,
                      comment: "How many rules are listed, out of all of them")
    }

    /// “12 rules, checked 2 hours ago”, for a subscribed group. Seconds aren't
    /// shown, so the text doesn't keep changing.
    public static func ruleCount(
        _ count: String, checkedAt date: Date, now: Date, locale: Locale = .autoupdatingCurrent
    ) -> String {
        let minutes = (max(0, now.timeIntervalSince(date)) / 60).rounded(.down)
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        let when = formatter.localizedString(fromTimeInterval: -60 * minutes)
        return String(localized: "\(count), checked \(when)", bundle: .module,
                      comment: "How many rules a subscribed group has, then when Rift last checked it for updates")
    }
}
