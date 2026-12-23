#if DEBUG
import RiftCore
import Foundation

/// Rules for the app's preview and for timing the Rules table. Debug only.
public enum RuleWorkspaceSamples {
    /// Adds rules that show every state and action, a second profile, a group
    /// that's off, and a blocklist too long for one rule.
    public static func everyday(adding base: RuleWorkspaceSnapshot, now: Date) throws -> RuleWorkspaceSnapshot {
        let maker = Maker(lineage: base.configuration.lineageID, now: now)
        let home = PolicyProfile(
            id: id(9_001), name: "Home", symbolName: "house", operationModeOverride: nil,
            createdAt: now, modifiedAt: now
        )
        let streaming = LocalRuleGroup(
            id: id(9_002), name: "Streaming", note: "", isEnabled: false, createdAt: now, modifiedAt: now
        )
        let tool = ProcessIdentity.unsigned(
            normalizedPath: "/usr/local/bin/sync-tool",
            fileHash: try CodeDigest(hex: String(repeating: "ab", count: 32), expectedByteCount: 32)
        )
        let https = try PortRange(443, 443)
        let rules = [
            try maker.rule(1, .filter(.allow), app("zoom.us", "BJ4HAAB9B3"), .anyEndpoint, ends: 42 * 60),
            try maker.rule(2, .filter(.allow), app("Slack", "BQR82RBBHL"), domains("slack.com"), port: https),
            try maker.rule(3, .filter(.deny), app("Google Chrome", "EQHXZ8M8AV"), domains("doubleclick.net")),
            try maker.rule(4, .filter(.deny), .exact(tool), .normalizedIPSet([
                IPInterval(exact: IPAddress("198.51.100.7")),
            ]), enabled: false),
            try maker.rule(5, .filter(.deny), app("Spotify", "2FNC3A47ZF"), hosts("audio4-ak.spotifycdn.com"),
                           group: streaming.id),
            try maker.rule(6, .filter(.allow), app("Mail"), hosts("smtp.fastmail.com"),
                           port: PortRange(465, 465), profile: home.id),
            try maker.rule(7, .filter(.allow), .appViaHelper(app: identity("Terminal"), helper: identity("git")),
                           hosts("github.com", "api.github.com", "codeload.github.com")),
            try maker.rule(8, .notification(.notify), .anyProcess, .endpointClass(.localNetwork)),
            try maker.rule(9, .privacy(.hide), app("Messages"), hosts("init.ess.apple.com")),
            try maker.rule(10, .filter(.ask), app("Discord", "53Q6R32WPB"), .anyEndpoint, reviewed: false),
            try maker.rule(11, .filter(.allow), app("WhatsApp", "57T9237FN3"), domains("whatsapp.net", "whatsapp.com"),
                           ends: 3 * 86_400),
            try maker.rule(12, .filter(.deny), app("Figma", "T8RA8NE3B7"),
                           hosts("telemetry-ingest-v2.us-west-2.prod.analytics.figma.com"), source: .imported),
            try maker.rule(13, .filter(.deny), .anyProcess, .anyEndpoint, direction: .incoming),
            try maker.rule(14, .filter(.allow), app("Maps"), domains("ls.apple.com"), flags: .protected,
                           source: .feature(identifier: "macos-services")),
        ]
        let phishing = try blocklist(servers: 1_240, lineage: base.configuration.lineageID, now: now)
        let configuration = base.configuration
        return snapshot(
            base, rules: configuration.rules + rules + phishing.rules, profiles: configuration.profiles + [home],
            groups: configuration.localGroups + [streaming],
            blocklists: configuration.blocklists + [phishing.source], now: now
        )
    }

    /// `count` different rules: 150 apps, long server names and every state.
    /// The same rules every time.
    public static func many(
        _ count: Int, adding base: RuleWorkspaceSnapshot, now: Date
    ) throws -> RuleWorkspaceSnapshot {
        let everyday = try everyday(adding: base, now: now)
        let maker = Maker(lineage: base.configuration.lineageID, now: now)
        let makers = ["Northwind", "Contoso", "Fabrikam", "Lumen", "Harbor", "Juniper", "Atlas", "Pixel", "Orbit", "Cobalt"]
        let kinds = [
            "Notes", "Sync", "Studio", "Mail", "Backup", "Player", "Terminal", "Drive", "Chat",
            "Calendar", "Reader", "Photos", "Launcher", "Remote", "Database",
        ]
        let hosts = ["api", "cdn", "telemetry", "updates", "assets", "wss-primary", "edge-chat", "metrics-ingest"]
        let regions = ["us-west-2", "eu-central-1", "ap-southeast-1", "sa-east-1"]
        let owners = ["cloudfront.net", "amazonaws.com", "googleapis.com", "akamaiedge.net", "fastly.net", "windows.net"]
        let actions: [RuleAction] = [
            .filter(.allow), .filter(.deny), .filter(.allow), .filter(.deny), .filter(.ask),
            .notification(.notify), .privacy(.hide),
        ]
        let profiles = everyday.configuration.profiles.map(\.id), groups = everyday.configuration.localGroups.map(\.id)
        let listed = RuleList(snapshot: everyday, now: now).rows.count
        let extra = try (0..<max(0, count - listed)).map { index in
            let name = "\(makers[index % makers.count]) \(kinds[(index / makers.count) % kinds.count])"
            let owner = owners[(index / 7) % owners.count], region = regions[index % regions.count]
            let host = "\(hosts[index % hosts.count])-\(index).\(region).prod.\(name.lowercased().replacingOccurrences(of: " ", with: "-")).\(owner)"
            let destination: DestinationCondition = switch index % 9 {
            case 0: try domains(host)
            case 1: try .normalizedIPSet([IPInterval(exact: IPAddress("198.51.\(index / 250 % 250).\(index % 250 + 1)"))])
            case 2: try RuleWorkspaceSamples.hosts(host, "backup-\(host)")
            default: try RuleWorkspaceSamples.hosts(host)
            }
            return try maker.rule(
                10_000 + index, actions[index % actions.count],
                index % 41 == 0 ? .anyProcess : app(name, "TEAM\(String(format: "%06d", index % 150))"), destination,
                port: index % 3 == 0 ? nil : PortRange(UInt16(1 + index % 60_000), UInt16(1 + index % 60_000)),
                direction: index % 31 == 0 ? .incoming : .outgoing,
                profile: index % 11 == 0 ? profiles[index / 11 % profiles.count] : nil,
                group: index % 13 == 0 ? groups[index / 13 % groups.count] : nil,
                ends: index % 17 == 0 ? TimeInterval(index % 34 == 0 ? -index : 60 * (index + 1)) : nil,
                enabled: index % 8 != 0, reviewed: index % 6 != 0, source: index % 5 == 0 ? .imported : .manual
            )
        }
        return snapshot(
            base, rules: everyday.configuration.rules + extra, profiles: everyday.configuration.profiles,
            groups: everyday.configuration.localGroups, blocklists: everyday.configuration.blocklists, now: now
        )
    }

    private static func blocklist(servers: Int, lineage: UUID, now: Date) throws -> BlocklistImportResult {
        let words = ["login", "secure", "account", "verify", "support", "wallet", "parcel", "bank"]
        let entries: [BlocklistEntry] = try (0..<servers).map { index in
            .domain(try DomainName("\(words[index % 8])-\(words[index / 8 % 8])-\(index).example"))
        }
        return try BlocklistImportBuilder.build(
            preparation: BlocklistImportBuilder.prepare(
                entries: entries, name: "Phishing Sites", contentHash: Data(repeating: 0x3B, count: 32)
            ),
            lineageID: lineage, now: now.addingTimeInterval(-7_200), sourceID: id(9_003)
        )
    }

    /// The same profiles and groups without any rules.
    public static func none(from base: RuleWorkspaceSnapshot) -> RuleWorkspaceSnapshot {
        snapshot(
            base, rules: [], profiles: base.configuration.profiles, groups: base.configuration.localGroups,
            blocklists: [], now: Date()
        )
    }

    private struct Maker {
        let lineage: UUID
        let now: Date

        func rule(
            _ number: Int, _ action: RuleAction, _ process: ProcessCondition, _ destination: DestinationCondition,
            port: PortRange? = nil, direction: DirectionCondition = .outgoing, profile: UUID? = nil,
            group: UUID? = nil, ends: TimeInterval? = nil, enabled: Bool = true, flags: RuleFlags = [],
            reviewed: Bool = true, source: RuleSource = .manual
        ) throws -> Rule {
            let created = now.addingTimeInterval(-Double(number % 400 + 1) * 40_000)
            return try Rule(
                id: id(number), lineageID: lineage, revision: 1, action: action, priority: .normal,
                process: process, destination: destination,
                transportProtocol: port == nil ? .anySupportedProtocol : .tcp, port: port, direction: direction,
                owner: .authorizedUser, profileID: profile, localGroupID: group,
                expiresAt: ends.map { now.addingTimeInterval($0) }, isEnabled: enabled, flags: flags,
                reviewState: reviewed ? .reviewed : .unreviewed, source: source, createdAt: created, modifiedAt: created
            )
        }
    }

    private static func snapshot(
        _ base: RuleWorkspaceSnapshot, rules: [Rule], profiles: [PolicyProfile], groups: [LocalRuleGroup],
        blocklists: [BlocklistSource]? = nil, now: Date
    ) -> RuleWorkspaceSnapshot {
        let configuration = base.configuration
        var usage = base.usage
        for (index, rule) in rules.enumerated() where usage[rule.id] == nil {
            let count = index % 4 == 1 ? 0 : (index * 37) % 1_900
            usage[rule.id] = RuleUsageValue(
                lowerBoundCount: count,
                lastUsedAt: count == 0 ? nil : now.addingTimeInterval(-Double(index % 500) * 5_000),
                coverage: index % 7 == 0 ? .partial : .complete
            )
        }
        return RuleWorkspaceSnapshot(
            configuration: PolicyConfigurationDraft(
                lineageID: configuration.lineageID, authorizedUID: configuration.authorizedUID,
                operationMode: configuration.operationMode, baseOperationMode: configuration.baseOperationMode,
                activeProfileID: configuration.activeProfileID,
                enabledLocalGroupIDs: configuration.enabledLocalGroupIDs, rules: rules, localGroups: groups,
                profiles: profiles, blocklists: blocklists ?? configuration.blocklists
            ),
            enforcementState: base.enforcementState, desiredTuple: base.desiredTuple,
            generation: base.generation, usage: usage
        )
    }

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "30000000-0000-4000-8000-%012d", number))!
    }

    private static func identity(_ name: String, _ team: String? = nil) throws -> ProcessIdentity {
        let code = try SignedCodeIdentity(teamIdentifier: team, signingIdentifier: name)
        return team == nil ? .applePlatform(code) : .developerID(code)
    }

    private static func app(_ name: String, _ team: String? = nil) throws -> ProcessCondition {
        .exact(try identity(name, team))
    }

    private static func hosts(_ names: String...) throws -> DestinationCondition {
        try .normalizedExactHostnameSet(names.map { try DomainName($0) })
    }

    private static func domains(_ names: String...) throws -> DestinationCondition {
        try .normalizedDomainSet(names.map { try DomainName($0) })
    }
}
#endif
