@testable import RiftControl
import RiftCore
import RiftIPC
import Foundation
import Testing

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let work = UUID(), home = UUID(), browsers = UUID(), streaming = UUID(), trackers = UUID()

// MARK: Rows

@Test func eachRuleIsOneRowInAppThenServerOrder() throws {
    let list = try makeList([
        rule(app: "Zoom", hosts: ["zoom.us"]),
        rule(app: "Alpha", hosts: ["b.example"]),
        rule(app: "Alpha", hosts: ["a.example"]),
        rule(process: .anyProcess),
    ])
    #expect(list.rows.map { plain($0.appName) } == ["Alpha", "Alpha", "Any App", "Zoom"])
    #expect(list.rows.map(\.server) == ["a.example", "b.example", "Any server", "zoom.us"])
}

@Test func aBlocklistIsOneRowHoweverManyRulesItNeeds() throws {
    let parts = try (0..<3).map { part in
        try rule(
            process: .anyProcess, hosts: (0..<4).map { "ad\($0).part\(part).example" }, priority: .blocklistDeny,
            flags: .sourceManaged, source: .blocklist(sourceID: trackers)
        )
    }
    let usage = [
        parts[0].id: RuleUsageValue(lowerBoundCount: 4, lastUsedAt: now, coverage: .complete),
        parts[1].id: RuleUsageValue(lowerBoundCount: 5, lastUsedAt: now.addingTimeInterval(-9), coverage: .complete),
    ]
    let list = try makeList(parts + [rule(app: "Mail")], usage: usage)
    let row = try #require(list.rows.first { !$0.isEditable })

    #expect(list.rows.count == 2)
    #expect(plain(row.server) == "Trackers, 12 servers")
    #expect(row.blocklistServers == 12)
    #expect(row.ruleIDs == parts.map(\.id))
    #expect(row.value.usage.lowerBoundCount == 9)
    #expect(row.value.usage.lastUsedAt == now)
    // One part has no usage, so the total can only be a lower bound.
    #expect(row.timesUsed == "≥9")
    #expect(list.rows(showing: [parts[2].id]) == [row.id])
    #expect(list.rows(showing: [UUID()]).isEmpty)
}

@Test func aBlocklistPageAndItsCopiedDetailsCountEveryServer() throws {
    // One rule holds at most 256 servers.
    let snapshot = try RuleWorkspaceSamples.everyday(adding: snapshot([]), now: now)
    let source = try #require(snapshot.configuration.blocklists.first { $0.name == "Phishing Sites" })
    let list = RuleList(snapshot: snapshot, now: now)
    var query = RuleListQuery()
    query.collection = .blocklist(source.id)
    let result = query.rows(in: list, now: now)
    let row = try #require(result.rows.first)

    #expect(result.rows.count == 1)
    #expect(row.ruleIDs.count == 5)
    #expect(row.blocklistServers == source.entryCount)
    #expect(row.blocklistServers == 1_240)
    #expect(plain(String(row.server.prefix(row.serverNameLength))) == "Phishing Sites")
    #expect(result.count == RulePlainLanguage.serverCount(1_240))
    query.filter = .allow
    #expect(query.rows(in: list, now: now).count == "0 of 1 rule")
}

@Test func copiedBlocklistDetailsCountEveryServer() throws {
    func part(hosts: [String] = [], domains: [String] = []) throws -> Rule {
        try rule(process: .anyProcess, hosts: hosts, domains: domains, priority: .blocklistDeny, flags: .sourceManaged,
                 source: .blocklist(sourceID: trackers))
    }
    let rules = try [
        part(hosts: (0..<256).map { "a\($0).example" }), part(hosts: ["b.example"]), part(domains: ["c.example", "d.example"]),
    ]
    let context = RuleWorkspaceQueryContext(configuration: snapshot(rules).configuration, now: now)
    let details = try #require(RuleWorkspaceCopyDetails.text(forBlocklist: rules, context: context))

    #expect(plain(details).contains("Blocklist: Trackers\n"))
    #expect(details.contains("Servers: 259\nNames: 257\nNames with subdomains: 2\nAddresses: 0\n"))
    #expect(try RuleWorkspaceCopyDetails.text(forBlocklist: [rule(app: "A")], context: context) == nil)
}

@Test func theServerColumnShowsTheFirstNameAndHowManyMore() throws {
    let list = try makeList([
        rule(app: "A", hosts: ["a.example"]),
        rule(app: "B", hosts: ["a.example", "b.example", "c.example"]),
        rule(app: "C", domains: ["slack.com"]),
        rule(app: "D", domains: ["slack.com", "slack-edge.com"]),
        rule(app: "E", hosts: ["a.example"], direction: .incoming),
        rule(app: "F", direction: .incoming),
    ])
    #expect(list.rows.map(\.server) == [
        "a.example", "a.example and 2 more", "slack.com and subdomains",
        "slack-edge.com, 1 more, and subdomains", "a.example, incoming", "Any server, incoming",
    ])
    #expect(list.rows[1].serverDetail == "a.example\nb.example\nc.example")
    // The name is what stays when the column is narrow.
    #expect(list.rows.map { String($0.server.prefix($0.serverNameLength)) } == [
        "a.example", "a.example", "slack.com", "slack-edge.com", "a.example", "",
    ])
}

@Test func appNamesUseTheVerifiedNameAndTellSharedNamesApart() throws {
    let chrome = try identity("com.google.Chrome", team: "EQHXZ8M8AV")
    let copy = try identity("com.example.chrome", team: "OTHERTEAM1")
    let helper = try identity("com.google.Chrome.helper", team: "EQHXZ8M8AV")
    let tool = ProcessIdentity.unsigned(
        normalizedPath: "/usr/local/bin/sync-tool",
        fileHash: try CodeDigest(hex: String(repeating: "ab", count: 32), expectedByteCount: 32)
    )
    let rules = try [
        rule(process: .exact(chrome)), rule(process: .exact(copy)), rule(process: .exact(tool)),
        rule(process: .appViaHelper(app: chrome, helper: helper)),
    ]
    let verified = "\u{2068}Google Chrome\u{2069}"

    let alone = try makeList([rules[0], rules[3]], names: [chrome: verified])
    #expect(alone.rows.map { plain($0.appName) } == ["Google Chrome", "Google Chrome via com.google.Chrome.helper"])

    let both = try makeList(Array(rules.prefix(3)), names: [chrome: verified, copy: verified])
    #expect(both.rows.map { plain($0.appName) } == [
        "Google Chrome (EQHXZ8M8AV)", "Google Chrome (OTHERTEAM1)", "sync-tool (unsigned)",
    ])
}

// MARK: Filters

private let filterCases: [(RuleListFilter, [String])] = [
    (.all, ["ask", "deny", "expired", "hide", "in", "notify", "off", "old", "plain", "review", "temporary"]),
    (.allow, ["expired", "in", "off", "old", "plain", "review", "temporary"]),
    (.block, ["deny"]), (.ask, ["ask"]), (.notify, ["notify"]), (.hide, ["hide"]),
    (.temporary, ["expired", "temporary"]), (.expired, ["expired"]), (.needsReview, ["review"]), (.incoming, ["in"]),
    (.active, ["ask", "deny", "hide", "in", "notify", "old", "plain", "review", "temporary"]),
    (.recentlyChanged, ["ask", "deny", "expired", "hide", "in", "notify", "off", "plain", "review", "temporary"]),
    (.recentlyUsed, ["plain"]), (.unused, ["deny"]), (.redundant, ["ask"]),
]

@Test(arguments: filterCases)
func aFilterListsItsRules(filter: RuleListFilter, expected: [String]) throws {
    let rules = try [
        rule(app: "plain"), rule(app: "deny", action: .filter(.deny)), rule(app: "ask", action: .filter(.ask)),
        rule(app: "notify", action: .notification(.notify)), rule(app: "hide", action: .privacy(.hide)),
        rule(app: "temporary", ends: 60), rule(app: "expired", ends: 0), rule(app: "off", enabled: false),
        rule(app: "review", reviewed: false), rule(app: "in", direction: .incoming),
        rule(app: "old", changed: -8 * 86_400),
    ]
    let usage = [
        rules[0].id: RuleUsageValue(lowerBoundCount: 3, lastUsedAt: now.addingTimeInterval(-60), coverage: .partial),
        rules[1].id: RuleUsageValue(lowerBoundCount: 0, lastUsedAt: nil, coverage: .complete),
        // Not known to be unused, because some history is missing.
        rules[2].id: RuleUsageValue(lowerBoundCount: 0, lastUsedAt: nil, coverage: .partial),
        rules[10].id: RuleUsageValue(lowerBoundCount: 3, lastUsedAt: now.addingTimeInterval(-8 * 86_400), coverage: .complete),
    ]
    var query = RuleListQuery()
    query.filter = filter
    let result = query.rows(in: try makeList(rules, usage: usage), redundant: [rules[2].id], now: now)

    #expect(result.rows.map { plain($0.appName) }.sorted() == expected)
    #expect(result.total == rules.count)
}

@Test func theMenuOffersEveryFilterOnce() {
    #expect(RuleListFilter.common == [.all, .allow, .block, .temporary, .needsReview])
    #expect(RuleListFilter.others.first == .active)
    #expect(RuleListFilter.common.count + RuleListFilter.others.count == RuleListFilter.allCases.count)
    #expect(Set(RuleListFilter.allCases.map(\.title)).count == RuleListFilter.allCases.count)
}

@Test func theFilterCombinesWithTheSidebarSelectionAndSearch() throws {
    let list = try makeList([
        rule(app: "Safari", action: .filter(.deny), hosts: ["ads.example"], profile: work, group: browsers),
        rule(app: "Safari", hosts: ["news.example"], profile: work),
        rule(app: "Mail", action: .filter(.deny), profile: home),
        rule(app: "Spotify", group: streaming),
        rule(process: .anyProcess, hosts: ["tracker.example"], priority: .blocklistDeny, flags: .sourceManaged,
             source: .blocklist(sourceID: trackers)),
    ])
    func names(_ change: (inout RuleListQuery) -> Void) -> (rows: [String], count: String) {
        var query = RuleListQuery()
        change(&query)
        let result = query.rows(in: list, now: now)
        return (result.rows.map { plain($0.appName) }, result.count)
    }

    #expect(names { $0.collection = .profile(work) } == (["Safari", "Safari"], "2 rules"))
    #expect(names { $0.collection = .profile(work); $0.filter = .block } == (["Safari"], "1 of 2 rules"))
    #expect(names { $0.collection = .localGroup(browsers); $0.filter = .allow } == ([], "0 of 1 rule"))
    #expect(names { $0.collection = .blocklist(trackers) }.rows == ["Any App"])
    #expect(names { $0.filter = .block } == (["Any App", "Mail", "Safari"], "3 of 5 rules"))
    #expect(names { $0.filter = .block; $0.search = "ads" } == (["Safari"], "1 of 5 rules"))
    #expect(names { $0.collection = .profile(home); $0.search = "safari" } == ([], "0 of 1 rule"))
    #expect(names { _ in }.count == "5 rules")
}

@Test func clearingFiltersKeepsTheSidebarSelection() throws {
    var query = RuleListQuery()
    query.collection = .profile(work)
    #expect(!query.isFiltered)
    query.filter = .block
    query.search = " "
    #expect(query.isFiltered)
    query.application = try identity("Safari")
    query.search = "ads"
    query.clearFilters()
    #expect(!query.isFiltered)
    #expect(query.collection == .profile(work))
}

@Test func searchFindsWhatARuleShowsAndEveryServerItCovers() throws {
    let hosts = (0..<200).map { "server-\($0).long-name.example" }
    let list = try makeList([
        rule(app: "MailClient", action: .filter(.deny), hosts: ["imap.example"], port: PortRange(5_353, 5_353),
             profile: work, group: browsers, source: .imported, note: "Review the DNS helper"),
        rule(process: .anyProcess, hosts: hosts, priority: .blocklistDeny, flags: .sourceManaged,
             source: .blocklist(sourceID: trackers)),
    ])
    func finds(_ search: String) -> [String] {
        var query = RuleListQuery()
        query.search = search
        return query.rows(in: list, now: now).rows.map { plain($0.appName) }
    }

    for search in ["mailclient", "IMAP.example 5353", "work browsers", "imported block", "dns helper", "mail TCP"] {
        #expect(finds(search) == ["MailClient"], "\(search)")
    }
    // The last of 200 names in a blocklist.
    #expect(finds("server-199") == ["Any App"])
    #expect(finds("trackers") == ["Any App"])
    #expect(finds("example").count == 2)
    #expect(finds("nothing-like-this").isEmpty)
}

@Test func rulesForAnAppAreTheOnesThatCanDecideItsConnections() throws {
    let safari = try identity("Safari"), impostor = try identity("Safari", team: "OTHERTEAM1")
    let helper = try identity("helper")
    let list = try makeList([
        rule(process: .exact(safari)), rule(process: .exact(impostor)), rule(process: .anyProcess),
        rule(process: .appViaHelper(app: safari, helper: helper)), rule(process: .exact(helper)),
    ])
    func processes(_ application: ProcessIdentity) -> Set<ProcessCondition> {
        var query = RuleListQuery()
        query.application = application
        return Set(query.rows(in: list, now: now).rows.map(\.rule.process))
    }
    #expect(processes(safari) == [.exact(safari), .anyProcess, .appViaHelper(app: safari, helper: helper)])
    #expect(processes(helper) == [.exact(helper), .anyProcess, .appViaHelper(app: safari, helper: helper)])
}

// MARK: Order

@Test func columnsSortBothWaysAndTiesStayInAppOrder() throws {
    let rules = try [
        rule(app: "Delta", action: .filter(.deny), hosts: ["c.example"], port: PortRange(443, 443)),
        rule(app: "Alpha", action: .filter(.deny), hosts: ["d.example"], enabled: false),
        rule(app: "Charlie", hosts: ["a.example"], port: PortRange(80, 80)),
        rule(app: "Bravo", hosts: ["b10.example"], ends: 60),
        rule(app: "Echo", hosts: ["b9.example"], ends: 3_600),
    ]
    let usage = Dictionary(uniqueKeysWithValues: rules.enumerated().map { index, rule in
        (rule.id, RuleUsageValue(lowerBoundCount: index * 3, lastUsedAt: index == 0 ? nil : now.addingTimeInterval(Double(index)),
                                 coverage: .complete))
    })
    let list = try makeList(rules, usage: usage)
    func order(_ sort: RuleListSort...) -> String {
        var query = RuleListQuery()
        query.sort = sort
        return query.rows(in: list, now: now).rows.map { String(plain($0.appName).first!) }.joined()
    }

    #expect(order(.init(.app)) == "ABCDE")
    #expect(order(.init(.app, order: .reverse)) == "EDCBA")
    #expect(order(.init(.action)) == "BCEAD")
    #expect(order(.init(.action, order: .reverse)) == "ADBCE")
    // Numbers in names sort by value, as in Finder.
    #expect(order(.init(.server)) == "CEBDA")
    #expect(order(.init(.enabled)) == "BCDEA")
    // In effect, then ending soonest, then off.
    #expect(order(.init(.status)) == "CDBEA")
    #expect(order(.init(.port)) == "ABECD")
    #expect(order(.init(.timesUsed, order: .reverse)) == "EBCAD")
    #expect(order(.init(.lastUsed, order: .reverse)) == "EBCAD")
    #expect(order(.init(.expires)) == "BEACD")
    // The column sorted before breaks ties.
    #expect(order(.init(.action), .init(.app, order: .reverse)) == "ECBDA")
}

@Test func precedenceOrderStartsWithTheRuleThatWins() throws {
    let list = try makeList([
        rule(process: .anyProcess), rule(app: "Safari"), rule(app: "Mail", priority: .high),
        rule(process: .anyProcess, hosts: ["ads.example"], priority: .blocklistDeny, flags: .sourceManaged,
             source: .blocklist(sourceID: trackers)),
    ])
    var query = RuleListQuery()
    query.sortsByPrecedence = true
    #expect(query.rows(in: list, now: now).rows.map { $0.blocklistServers != nil ? "list" : plain($0.appName) }
        == ["list", "Mail", "Safari", "Any App"])
    query.sortsByPrecedence = false
    #expect(query.sort == [RuleListSort(.app)])
}

@Test func recentFiltersListTheNewestFirstAndThenGiveTheOrderBack() throws {
    let list = try makeList([
        rule(app: "Alpha", changed: -300), rule(app: "Bravo", changed: -100), rule(app: "Charlie", changed: -200),
    ])
    var query = RuleListQuery()
    query.sort = [RuleListSort(.server)]
    query.filter = .recentlyChanged
    #expect(query.rows(in: list, now: now).rows.map { plain($0.appName) } == ["Bravo", "Charlie", "Alpha"])
    query.filter = .recentlyUsed
    #expect(query.sort == [RuleListSort(.lastUsed, order: .reverse)])
    query.filter = .allow
    #expect(query.sort == [RuleListSort(.server)])
    // A header clicked while the filter is on stays.
    query.filter = .recentlyChanged
    query.sort = [RuleListSort(.app)]
    query.filter = .all
    #expect(query.sort == [RuleListSort(.app)])
}

// MARK: Status

@Test func statusIsAWordOrWhenTheRuleEnds() throws {
    let list = try makeList([
        rule(app: "A"), rule(app: "B", enabled: false), rule(app: "C", ends: -1), rule(app: "D", profile: home),
        rule(app: "E", group: streaming), rule(app: "F", ends: 42 * 60), rule(app: "G", ends: 42 * 60, enabled: false),
    ])
    func status(at time: Date) -> [String] { list.rows.map { RulePlainLanguage.status($0, now: time) } }

    #expect(status(at: now) == ["Active", "Off", "Expired", "Other profile", "Group off", "Ends in 42 minutes", "Off"])
    // Time passes without the list being loaded again.
    #expect(status(at: now.addingTimeInterval(41 * 60 + 30))[5] == "Ends in 1 minute")
    #expect(status(at: now.addingTimeInterval(42 * 60))[5] == "Expired")
    #expect(list.rows[5].state(at: now.addingTimeInterval(42 * 60)) == .expired)
}

@Test func statusSaysWhenTheFilterDoesntHaveTheRuleYet() throws {
    let rules = try [rule(app: "A", ends: 60)]
    #expect(RulePlainLanguage.status(try makeList(rules, state: .savedPendingEnforcement).rows[0], now: now) == "Waiting for filter")
    #expect(RulePlainLanguage.status(try makeList(rules, state: .applyFailed).rows[0], now: now) == "Not applied")
}

private let endCases: [(Int, String)] = [
    (30, "Ends in 1 minute"), (59 * 60, "Ends in 59 minutes"), (60 * 60, "Ends in 1 hour"),
    (100 * 60, "Ends in 2 hours"), (24 * 3_600, "Ends in 24 hours"), (36 * 3_600, "Ends in 2 days"),
    (3 * 86_400, "Ends in 3 days"),
]

@Test(arguments: endCases)
func endsInRoundsToOneUnit(seconds: Int, expected: String) {
    #expect(RulePlainLanguage.ends(now.addingTimeInterval(Double(seconds)), now: now, locale: Locale(identifier: "en_US")) == expected)
}

@Test func aSubscribedGroupSaysWhenItWasChecked() {
    func text(secondsAgo: TimeInterval) -> String {
        RulePlainLanguage.ruleCount(
            "12 rules", checkedAt: now.addingTimeInterval(-secondsAgo), now: now, locale: Locale(identifier: "en_US")
        )
    }
    #expect(text(secondsAgo: -5) == "12 rules, checked now")
    #expect(text(secondsAgo: 59) == "12 rules, checked now")
    #expect(text(secondsAgo: 119) == "12 rules, checked 1 minute ago")
    #expect(text(secondsAgo: 7_300) == "12 rules, checked 2 hours ago")
}

// MARK: Speed

@Test func aLongListSortsAndSearchesQuickly() throws {
    let list = RuleList(snapshot: try RuleWorkspaceSamples.many(5_000, adding: snapshot([]), now: now), now: now)
    #expect(list.rows.count == 5_000)
    #expect(Set(list.rows.map { $0.state(at: now) }).isSuperset(of: [.active, .off, .expired, .otherProfile, .groupOff]))
    #expect(Set(list.rows.map(\.rule.action)).count == 5)
    let time = ContinuousClock().measure {
        for key in RuleListSort.Key.allCases {
            var query = RuleListQuery()
            query.sort = [RuleListSort(key, order: .reverse)]
            query.search = "northwind"
            #expect(!query.rows(in: list, now: now).rows.isEmpty)
        }
    }
    // Generous, because tests run unoptimized and side by side.
    #expect(time < .seconds(3))
}

// MARK: Helpers

private func plain(_ text: String) -> String { text.filter { $0 != "\u{2068}" && $0 != "\u{2069}" } }

private func identity(_ name: String, team: String? = "EXAMPLE001") throws -> ProcessIdentity {
    .developerID(try SignedCodeIdentity(teamIdentifier: team, signingIdentifier: name))
}

private func rule(
    app: String? = nil, process: ProcessCondition? = nil, action: RuleAction? = nil, hosts: [String] = [],
    domains: [String] = [], port: PortRange? = nil, direction: DirectionCondition = .outgoing,
    priority: RulePriority = .normal, profile: UUID? = nil, group: UUID? = nil, ends: TimeInterval? = nil,
    enabled: Bool = true, reviewed: Bool = true, flags: RuleFlags = [], source: RuleSource = .manual,
    note: String = "", changed: TimeInterval = -60
) throws -> Rule {
    let destination: DestinationCondition = if !hosts.isEmpty {
        try .normalizedExactHostnameSet(hosts.map { try DomainName($0) })
    } else if !domains.isEmpty {
        try .normalizedDomainSet(domains.map { try DomainName($0) })
    } else {
        .anyEndpoint
    }
    return try Rule(
        id: UUID(), lineageID: UUID(uuidString: "00000000-0000-0000-0000-000000000099")!, revision: 1,
        action: action ?? .filter(priority == .blocklistDeny ? .deny : .allow), priority: priority,
        process: process ?? .exact(identity(app ?? "App")), destination: destination,
        transportProtocol: port == nil ? .anySupportedProtocol : .tcp, port: port, direction: direction,
        owner: .authorizedUser, profileID: profile, localGroupID: group,
        expiresAt: ends.map { now.addingTimeInterval($0) }, isEnabled: enabled, flags: flags,
        reviewState: reviewed ? .reviewed : .unreviewed, source: source, notes: note,
        createdAt: now.addingTimeInterval(changed), modifiedAt: now.addingTimeInterval(changed)
    )
}

private func snapshot(
    _ rules: [Rule], usage: [UUID: RuleUsageValue] = [:], state: PolicyOutboxState = .enforced
) -> RuleWorkspaceSnapshot {
    let lineage = rules.first?.lineageID ?? UUID()
    func profile(_ id: UUID, _ name: String) -> PolicyProfile {
        PolicyProfile(id: id, name: name, symbolName: nil, operationModeOverride: nil, createdAt: now, modifiedAt: now)
    }
    func group(_ id: UUID, _ name: String, isEnabled: Bool) -> LocalRuleGroup {
        LocalRuleGroup(id: id, name: name, note: "", isEnabled: isEnabled, createdAt: now, modifiedAt: now)
    }
    return RuleWorkspaceSnapshot(
        configuration: PolicyConfigurationDraft(
            lineageID: lineage, authorizedUID: 501, operationMode: .silentAllow, activeProfileID: work,
            enabledLocalGroupIDs: [browsers], rules: rules,
            localGroups: [group(browsers, "Browsers", isEnabled: true), group(streaming, "Streaming", isEnabled: false)],
            profiles: [profile(work, "Work"), profile(home, "Home")],
            blocklists: [BlocklistSource(
                id: trackers, name: "Trackers", importedAt: now, entryCount: 1, domainEntryCount: 1,
                addressEntryCount: 0, contentHash: Data(repeating: 1, count: 32), status: .active
            )]
        ),
        enforcementState: state,
        desiredTuple: PolicyTuple(lineageID: lineage, generation: 1, hash: Data(repeating: 1, count: 32)),
        generation: 1, usage: usage
    )
}

private func makeList(
    _ rules: [Rule], usage: [UUID: RuleUsageValue] = [:], names: [ProcessIdentity: String] = [:],
    state: PolicyOutboxState = .enforced
) throws -> RuleList {
    RuleList(snapshot: snapshot(rules, usage: usage, state: state), appNames: names, now: now)
}
