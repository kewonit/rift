#if DEBUG
import RiftControl
import RiftCore
import RiftIPC
import Foundation

enum MonitorFixtureData {
    enum Scenario: String {
        case live
        case empty
        case burst
        case denied
        case unresolved
        case missingOrigin = "missing-origin"
        case rulesFailure = "rules-failure"
        case healthSetup = "health-setup"
        case alertDeliveryFailure = "alert-delivery-failure"
        case longNames = "long-names"
    }

    static let canary = "RIFT_UI_FIXTURE_ONLY_7F4C2A91"
    static let referenceNow = Date(timeIntervalSince1970: 1_786_444_800)
    private static let previewProfileID = UUID(uuid: (
        0x20, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1
    ))
    private static let previewGroupID = UUID(uuid: (
        0x20, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 2
    ))
    private static let previewBlocklistID = UUID(uuid: (
        0x20, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 3
    ))

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture")
    }

    static var usesStatusMenuPreview: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture-status-menu")
    }

    static var scenario: Scenario {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--ui-fixture-state"),
              arguments.indices.contains(flag + 1) else { return .live }
        return Scenario(rawValue: arguments[flag + 1].lowercased()) ?? .live
    }

    static func signalVisualReadiness() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--ui-fixture-ready-file"),
              arguments.indices.contains(flag + 1) else { return }
        let url = URL(fileURLWithPath: arguments[flag + 1])
        guard url.deletingLastPathComponent().path == "/private/tmp",
              url.lastPathComponent.hasPrefix("rift-ui-ready-") else {
            reportReadinessFailure("refused an unsafe destination")
            return
        }
        let payload = Data("ready\n".utf8)
        if (try? Data(contentsOf: url)) == payload { return }
        do {
            try payload.write(to: url, options: .withoutOverwriting)
        } catch {
            reportReadinessFailure(error.localizedDescription)
        }
    }

    private static func reportReadinessFailure(_ message: String) {
        FileHandle.standardError.write(Data("Rift fixture readiness: \(message)\n".utf8))
    }

    private static let baseRows: [MonitorEventRow] = (try? makeRows()) ?? []
    static var rows: [MonitorEventRow] {
        switch scenario {
        case .empty: []
        case .denied:
            baseRows.filter { $0.event.outcome == .blocked }
        case .unresolved:
            baseRows.filter { $0.event.reason != .concreteDecision }
        case .burst:
            MonitorFixtureStream.rows(merging: baseRows)
        case .longNames:
            longNameRows + baseRows
        case .live, .missingOrigin, .rulesFailure, .healthSetup, .alertDeliveryFailure:
            baseRows
        }
    }
    static let rules: [Rule] = (try? makeRules()) ?? []

    static let ruleWorkspaceSnapshot: RuleWorkspaceSnapshot = {
        let lineage = rules.first?.lineageID
            ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
        let profile = PolicyProfile(
            id: previewProfileID,
            name: "Work",
            symbolName: "briefcase",
            operationModeOverride: .alert,
            createdAt: referenceNow.addingTimeInterval(-604_800),
            modifiedAt: referenceNow.addingTimeInterval(-86_400)
        )
        let group = LocalRuleGroup(
            id: previewGroupID,
            name: "Browsers",
            note: "Interactive clients",
            isEnabled: true,
            createdAt: referenceNow.addingTimeInterval(-604_800),
            modifiedAt: referenceNow.addingTimeInterval(-43_200)
        )
        let blocklist = BlocklistSource(
            id: previewBlocklistID,
            name: "Ads and Trackers",
            importedAt: referenceNow.addingTimeInterval(-10_800),
            entryCount: 1,
            domainEntryCount: 1,
            addressEntryCount: 0,
            contentHash: Data(repeating: 0x2A, count: 32),
            status: .active
        )
        let configuration = PolicyConfigurationDraft(
            lineageID: lineage,
            authorizedUID: 501,
            operationMode: .alert,
            baseOperationMode: .silentAllow,
            activeProfileID: previewProfileID,
            enabledLocalGroupIDs: [previewGroupID],
            rules: rules,
            localGroups: [group],
            profiles: [profile],
            blocklists: [blocklist]
        )
        let usage = Dictionary(uniqueKeysWithValues: rules.enumerated().map { index, rule in
            (rule.id, RuleUsageValue(
                lowerBoundCount: (index + 1) * 7,
                lastUsedAt: referenceNow.addingTimeInterval(TimeInterval(-index * 900)),
                coverage: index % 3 == 0 ? .partial : .complete
            ))
        })
        return RuleWorkspaceSnapshot(
            configuration: configuration,
            enforcementState: .enforced,
            desiredTuple: PolicyTuple(
                lineageID: lineage,
                generation: 7,
                hash: Data(repeating: 7, count: 32)
            ),
            generation: 7,
            usage: usage
        )
    }()

    static func ruleRows(filter: RuleListFilter, search: String) -> [RuleRowViewValue] {
        ruleWorkspaceSnapshot.rows(filter: filter, search: search)
    }

    static func decisionBuckets(
        from start: Date,
        to end: Date,
        width: TimeInterval,
        anchor: Date? = nil
    ) -> [DecisionBucket] {
        guard width >= 60 else { return [] }
        var values: [Date: DecisionBucket] = [:]
        for row in rows where row.event.occurredAt >= start && row.event.occurredAt < end {
            let event = row.event
            guard let key = DecisionBucketGrid.bucketStart(
                for: event.occurredAt,
                anchor: anchor,
                width: width
            ) else { continue }
            let current = values[key]
                ?? DecisionBucket(start: key, allowed: 0, denied: 0, unresolved: 0)
            let tally = event.tally
            values[key] = DecisionBucket(
                start: key,
                allowed: current.allowed + (tally == .allowed ? 1 : 0),
                denied: current.denied + (tally == .blocked ? 1 : 0),
                unresolved: current.unresolved + (tally == .noRule ? 1 : 0)
            )
        }
        return values.values.sorted { $0.start < $1.start }
    }

    private static func makeRows() throws -> [MonitorEventRow] {
        try (0..<54).map { index in
            try makeRow(
                index: index,
                addressIndex: index,
                occurredAt: referenceNow.addingTimeInterval(-fixtureAge(for: index))
            )
        }
    }

    /// An app in the preview, with the identity macOS would report for it.
    struct FixtureApp {
        let name: String
        let team: String?
        let path: String

        var identity: ProcessIdentity {
            get throws {
                let value = try SignedCodeIdentity(teamIdentifier: team, signingIdentifier: name)
                return team == nil ? .applePlatform(value) : .developerID(value)
            }
        }
    }

    /// One destination an app reaches in the preview.
    struct FixtureDestination {
        let host: String
        let country: String
        var port: UInt16 = 443
        var blocked = false
        var udp = false
    }

    static func apple(_ name: String, _ folder: String = "/System/Applications") -> FixtureApp {
        FixtureApp(name: name, team: nil, path: "\(folder)/\(name).app/Contents/MacOS/\(name)")
    }

    static func thirdParty(_ name: String, team: String, executable: String? = nil) -> FixtureApp {
        FixtureApp(
            name: name, team: team,
            path: "/Applications/\(name).app/Contents/MacOS/\(executable ?? name)"
        )
    }

    /// The preview's apps, each with three destinations an everyday Mac reaches.
    private static let catalog: [(FixtureApp, [FixtureDestination])] = [
        (thirdParty("Slack", team: "BQR82RBBHL"), [
            .init(host: "wss-primary.slack.com", country: "US"),
            .init(host: "edgeapi.slack.com", country: "US"),
            .init(host: "files.slack.com", country: "US"),
        ]),
        (thirdParty("Google Chrome", team: "EQHXZ8M8AV"), [
            .init(host: "www.nikkei.com", country: "JP"),
            .init(host: "docs.google.com", country: "US", udp: true),
            .init(host: "www.google-analytics.com", country: "US", blocked: true),
        ]),
        (apple("Safari", "/Applications"), [
            .init(host: "securepubads.g.doubleclick.net", country: "US", blocked: true),
            .init(host: "www.apple.com", country: "US"),
            .init(host: "news.ycombinator.com", country: "US"),
        ]),
        (thirdParty("Spotify", team: "2FNC3A47ZF"), [
            .init(host: "spclient.wg.spotify.com", country: "SE"),
            .init(host: "audio4-ak.spotifycdn.com", country: "NL"),
            .init(host: "api.spotify.com", country: "SE"),
        ]),
        (apple("Mail"), [
            .init(host: "imap.gmail.com", country: "US", port: 993),
            .init(host: "p63-imap.mail.me.com", country: "US", port: 993),
            .init(host: "smtp.fastmail.com", country: "AU", port: 465),
        ]),
        (thirdParty("Figma", team: "T8RA8NE3B7"), [
            .init(host: "www.figma.com", country: "US"),
            .init(host: "s3-alpha.figma.com", country: "US"),
            .init(host: "api.figma.com", country: "US"),
        ]),
        (apple("Music"), [
            .init(host: "amp-api.music.apple.com", country: "US"),
            .init(host: "aod.itunes.apple.com", country: "US"),
            .init(host: "play.itunes.apple.com", country: "US"),
        ]),
        (thirdParty("zoom.us", team: "BJ4HAAB9B3"), [
            .init(host: "zoom.us", country: "US"),
            .init(host: "us05web.zoom.us", country: "US"),
            .init(host: "zoom.us", country: "US"),
        ]),
        (apple("Messages"), [
            .init(host: "identity.ess.apple.com", country: "US"),
            .init(host: "init.ess.apple.com", country: "US"),
            .init(host: "query.ess.apple.com", country: "US"),
        ]),
        (thirdParty("Discord", team: "53Q6R32WPB"), [
            .init(host: "gateway.discord.gg", country: "US"),
            .init(host: "cdn.discordapp.com", country: "US"),
            .init(host: "media.discordapp.net", country: "SG"),
        ]),
        (thirdParty("Visual Studio Code", team: "UBF8T346G9", executable: "Electron"), [
            .init(host: "mobile.events.data.microsoft.com", country: "IE", blocked: true),
            .init(host: "marketplace.visualstudio.com", country: "US"),
            .init(host: "update.code.visualstudio.com", country: "US"),
        ]),
        (thirdParty("WhatsApp", team: "57T9237FN3"), [
            .init(host: "g.whatsapp.net", country: "DE"),
            .init(host: "mmg.whatsapp.net", country: "DE"),
            .init(host: "web.whatsapp.com", country: "IN"),
        ]),
        (apple("Maps"), [
            .init(host: "gspe19-ssl.ls.apple.com", country: "US"),
            .init(host: "gsp-ssl.ls.apple.com", country: "US"),
            .init(host: "cdn.apple-mapkit.com", country: "US"),
        ]),
        (apple("Photos"), [
            .init(host: "p63-content.icloud.com", country: "US"),
            .init(host: "cvws.icloud-content.com", country: "US"),
            .init(host: "gateway.icloud.com", country: "US"),
        ]),
        (apple("Terminal", "/System/Applications/Utilities"), [
            .init(host: "github.com", country: "US"),
            .init(host: "formulae.brew.sh", country: "DE"),
            .init(host: "registry.npmjs.org", country: "US"),
        ]),
        (apple("Calendar"), [
            .init(host: "caldav.icloud.com", country: "US"),
            .init(host: "calendar.google.com", country: "US"),
            .init(host: "p52-caldav.icloud.com", country: "US"),
        ]),
        (apple("App Store"), [
            .init(host: "apps.apple.com", country: "US"),
            .init(host: "xp.apple.com", country: "US", blocked: true),
            .init(host: "buy.itunes.apple.com", country: "US"),
        ]),
        (apple("News"), [
            .init(host: "news-assets.apple.com", country: "GB"),
            .init(host: "c.apple.news", country: "US"),
            .init(host: "news-edge.apple.com", country: "US"),
        ]),
    ]

    private static func entry(for addressIndex: Int) -> (FixtureApp, FixtureDestination) {
        if scenario == .longNames, addressIndex >= longNameStart {
            return longNames[(addressIndex - longNameStart) % longNames.count]
        }
        let (app, destinations) = catalog[addressIndex % catalog.count]
        return (app, destinations[(addressIndex / catalog.count) % destinations.count])
    }

    private static func appIdentity(named name: String) throws -> ProcessIdentity {
        guard let app = catalog.first(where: { $0.0.name == name })?.0 else { throw FixtureError.unknownApp }
        return try app.identity
    }

    /// Builds one synthetic connection. `addressIndex` picks the app, its
    /// destination, the documentation address and so the preview country; it
    /// must stay below 254.
    static func makeRow(index: Int, addressIndex: Int, occurredAt: Date) throws -> MonitorEventRow {
        let provider = try requiredUUID("612E26C2-C04B-42EA-90E9-78BD0567799C")
        let (app, destination) = entry(for: addressIndex)
        let identity = try app.identity
        let host = try DomainName(destination.host)
        let address = try IPAddress(address(for: addressIndex))
        let endpoint = Endpoint(
            address: address,
            port: destination.port,
            hostname: host,
            hostnameCoverage: .observed,
            classes: [],
            interfaceSnapshotGeneration: 1
        )
        let flow = FlowDescriptor(
            flowID: try requiredUUID(String(
                format: "00000000-0000-4000-8000-%012d", index + 1
            )),
            observedAt: occurredAt,
            sourceAppIdentity: identity,
            sourceProcessIdentity: identity,
            owner: .user(uid: 501),
            direction: .outgoing,
            transportProtocol: destination.udp ? .udp : .tcp,
            localEndpoint: nil,
            remoteEndpoint: endpoint,
            observedHostname: host,
            metadataConfidence: [.appIdentity, .endpoint, .observedHostname, .owner]
        )
        let reason: RuntimeEventReason = switch index {
        case _ where destination.blocked: .concreteDecision
        case _ where index % 13 == 0: .unmatchedModeFallback
        case _ where index % 17 == 1: .promptDeadlineFallback
        default: .concreteDecision
        }
        let missingBytes = destination.blocked || index % 10 == 0
        let scale = UInt64(index % 54 + 1)
        return MonitorEventRow(
            event: RuntimeEvent(
                providerEpoch: provider,
                sequence: UInt64(index + 1),
                occurredAt: occurredAt,
                flow: flow,
                action: destination.blocked ? .deny : .allow,
                reason: reason,
                policy: nil,
                processes: FlowProcessDetails(
                    process: ObservedProcess(
                        processID: Int32(400 + (addressIndex % catalog.count) * 37),
                        executablePath: app.path
                    ),
                    app: nil
                )
            ),
            coverage: missingBytes ? .partial : .complete,
            closedAt: missingBytes ? nil : occurredAt.addingTimeInterval(75),
            bytesInbound: missingBytes ? nil : 42_000 * scale,
            bytesOutbound: missingBytes ? nil : 11_000 * scale,
            flowEndReason: missingBytes ? nil : .networkExtensionReport
        )
    }

    private static func makeRules() throws -> [Rule] {
        let lineage = try requiredUUID("A4F31042-EA13-4D42-B307-AB1D70160322")
        let specifications: [(String, String, FilterAction, UInt16, Bool)] = [
            ("Safari", "www.apple.com", .allow, 443, true),
            ("Calendar", "caldav.icloud.com", .allow, 443, true),
            ("Google Chrome", "www.google-analytics.com", .deny, 443, true),
            ("Visual Studio Code", "mobile.events.data.microsoft.com", .deny, 443, false),
            ("Mail", "imap.gmail.com", .ask, 993, true),
            ("Spotify", "spclient.wg.spotify.com", .allow, 443, true),
        ]
        let manualRules = try specifications.enumerated().map { index, value in
            let (appName, hostname, action, port, enabled) = value
            let identity = try appIdentity(named: appName)
            let createdAt = referenceNow.addingTimeInterval(TimeInterval(-(index + 1) * 86_400))
            return try Rule(
                id: requiredUUID(String(
                    format: "10000000-0000-4000-8000-%012d", index + 1
                )),
                lineageID: lineage,
                revision: UInt64(index + 1),
                action: .filter(action),
                priority: .normal,
                process: .exact(identity),
                destination: .exactHostnameSet([try DomainName(hostname)]),
                transportProtocol: .tcp,
                port: try PortRange(port, port),
                direction: .outgoing,
                owner: .authorizedUser,
                profileID: index < 2 ? previewProfileID : nil,
                localGroupID: index == 0 || index == 2 ? previewGroupID : nil,
                expiresAt: index == 4 ? referenceNow.addingTimeInterval(86_400) : nil,
                isEnabled: enabled,
                reviewState: index == 2 ? .unreviewed : .reviewed,
                notes: index == 2 ? "Analytics, not needed for browsing" : "",
                createdAt: createdAt,
                modifiedAt: createdAt.addingTimeInterval(3_600)
            )
        }
        let blocklistRule = try Rule(
            id: requiredUUID("10000000-0000-4000-8000-000000000007"),
            lineageID: lineage,
            revision: 7,
            action: .filter(.deny),
            priority: .blocklistDeny,
            process: .anyProcess,
            destination: .normalizedExactHostnameSet([try DomainName("securepubads.g.doubleclick.net")]),
            transportProtocol: .anySupportedProtocol,
            port: nil,
            direction: .bidirectional,
            owner: .authorizedUser,
            flags: [.sourceManaged],
            source: .blocklist(sourceID: previewBlocklistID),
            createdAt: referenceNow.addingTimeInterval(-10_800),
            modifiedAt: referenceNow.addingTimeInterval(-10_800)
        )
        return manualRules + [blocklistRule]
    }

    /// Preview countries for the documentation-only addresses fixture rows use.
    static func countryCode(for address: IPAddress) -> String? {
        guard address.family == .ipv4, let last = address.bytes.last, last > 0 else { return nil }
        return entry(for: Int(last) - 1).1.country
    }

    private static func address(for index: Int) -> String {
        switch index % 3 {
        case 0: "192.0.2.\(index + 1)"
        case 1: "198.51.100.\(index + 1)"
        default: "203.0.113.\(index + 1)"
        }
    }

    private static func fixtureAge(for index: Int) -> TimeInterval {
        if index < 12 { return TimeInterval(index * 45) }
        if index < 24 { return 600 + TimeInterval(index - 11) * 1_800 }
        if index < 36 { return 22_200 + TimeInterval(index - 23) * 21_600 }
        return 281_400 + TimeInterval(index - 35) * 129_600
    }

    private static func requiredUUID(_ value: String) throws -> UUID {
        guard let result = UUID(uuidString: value) else { throw FixtureError.invalidUUID }
        return result
    }

    private enum FixtureError: Error {
        case invalidUUID
        case unknownApp
    }
}
#endif
