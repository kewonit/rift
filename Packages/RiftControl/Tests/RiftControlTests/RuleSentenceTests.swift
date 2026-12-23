import Foundation
import RiftControl
import RiftCore
import Testing

private typealias Language = RulePlainLanguage

private func sentence(
    _ action: RuleAction = .filter(.deny),
    app: String = "Slack",
    to destination: DestinationCondition,
    transport: ProtocolCondition = .anySupportedProtocol,
    port: PortRange? = nil,
    direction: DirectionCondition = .outgoing,
    duration: RulePlainLanguage.Duration = .always,
    now: Date = Date()
) -> String {
    Language.sentence(
        action: action, application: app, destination: destination, transport: transport,
        port: port, direction: direction, duration: duration, now: now
    )
}

private func hosts(_ names: String...) throws -> DestinationCondition {
    try .normalizedExactHostnameSet(names.map { try DomainName($0) })
}

private func domains(_ names: String...) throws -> DestinationCondition {
    try .normalizedDomainSet(names.map { try DomainName($0) })
}

private func addresses(_ values: String...) throws -> DestinationCondition {
    try .normalizedIPSet(values.map { IPInterval(exact: try IPAddress($0)) })
}

@Test func eachActionHasItsOwnSentence() throws {
    let slack = try domains("slack.com")
    #expect(sentence(.filter(.deny), to: slack) == "Blocks Slack from slack.com and subdomains.")
    #expect(sentence(.filter(.allow), to: slack) == "Allows Slack to connect to slack.com and subdomains.")
    #expect(sentence(.filter(.ask), to: slack) == "Asks before Slack connects to slack.com and subdomains.")
    #expect(sentence(.notification(.notify), to: slack)
        == "Notifies you when Slack connects to slack.com and subdomains.")
    #expect(sentence(.privacy(.hide), to: slack)
        == "Hides connections from Slack to slack.com and subdomains on the Map and in history.")
}

@Test func incomingRulesSayWhereTheConnectionComesFrom() throws {
    func incoming(_ action: RuleAction, _ destination: DestinationCondition = .anyEndpoint) -> String {
        sentence(action, to: destination, direction: .incoming)
    }
    #expect(incoming(.filter(.deny)) == "Blocks incoming connections to Slack.")
    #expect(incoming(.filter(.allow)) == "Allows incoming connections to Slack.")
    #expect(incoming(.filter(.ask)) == "Asks about incoming connections to Slack.")
    #expect(incoming(.notification(.notify)) == "Notifies you about incoming connections to Slack.")
    #expect(incoming(.privacy(.hide)) == "Hides incoming connections to Slack on the Map and in history.")
    #expect(incoming(.filter(.allow), .endpointClass(.localNetwork))
        == "Allows incoming connections to Slack from the local network.")
    #expect(incoming(.filter(.deny), try addresses("198.51.100.7"))
        == "Blocks incoming connections to Slack at 198.51.100.7.")
}

@Test func rulesForBothDirectionsSaySo() throws {
    func both(_ action: RuleAction, _ destination: DestinationCondition = .anyEndpoint) -> String {
        sentence(action, to: destination, direction: .bidirectional)
    }
    #expect(both(.filter(.deny)) == "Blocks connections to and from Slack.")
    #expect(both(.filter(.allow)) == "Allows connections to and from Slack.")
    #expect(both(.filter(.ask)) == "Asks about connections to and from Slack.")
    #expect(both(.notification(.notify)) == "Notifies you about connections to and from Slack.")
    #expect(both(.privacy(.hide)) == "Hides connections to and from Slack on the Map and in history.")
    #expect(both(.filter(.deny), .endpointClass(.localNetwork))
        == "Blocks connections to and from Slack on the local network.")
    #expect(both(.filter(.deny), try addresses("198.51.100.7"))
        == "Blocks connections to and from Slack at 198.51.100.7.")
}

@Test func everyKindOfServerReadsNaturally() throws {
    #expect(sentence(to: try hosts("slack.com")) == "Blocks Slack from slack.com.")
    #expect(sentence(to: try addresses("198.51.100.7")) == "Blocks Slack from 198.51.100.7.")
    #expect(sentence(to: .anyEndpoint) == "Blocks Slack from any server.")
    #expect(sentence(to: .endpointClass(.localNetwork)) == "Blocks Slack from the local network.")
    #expect(sentence(to: .endpointClass(.bonjour)) == "Blocks Slack from Bonjour.")
    #expect(sentence(to: .endpointClass(.multicast)) == "Blocks Slack from multicast addresses.")
    #expect(sentence(to: .endpointClass(.broadcast)) == "Blocks Slack from broadcast addresses.")
}

@Test func aLongListOfServersIsShortened() throws {
    #expect(sentence(to: try hosts("a.test", "b.test")) == "Blocks Slack from a.test and b.test.")
    #expect(sentence(to: try hosts("a.test", "b.test", "c.test", "d.test"))
        == "Blocks Slack from a.test, b.test and 2 more servers.")
    #expect(sentence(to: try domains("a.test", "b.test")) == "Blocks Slack from a.test, b.test and subdomains.")
    #expect(sentence(to: try domains("a.test", "b.test", "c.test", "d.test"))
        == "Blocks Slack from a.test, b.test, 2 more domains and subdomains.")
}

@Test func portsAndProtocolsAreNamedOnlyWhenTheRuleHasThem() throws {
    let slack = try hosts("slack.com")
    let one = try PortRange(8_443, 8_443)
    let list = try PortRange.parse("80, 8000-8080")
    #expect(sentence(to: slack, port: one) == "Blocks Slack from slack.com on port 8443.")
    #expect(sentence(to: slack, port: list) == "Blocks Slack from slack.com on ports 80, 8000–8080.")
    #expect(sentence(to: slack, transport: .tcp, port: one) == "Blocks Slack from slack.com on TCP port 8443.")
    #expect(sentence(to: slack, transport: .udp, port: list) == "Blocks Slack from slack.com on UDP ports 80, 8000–8080.")
    #expect(sentence(to: slack, transport: .udp) == "Blocks Slack from slack.com over UDP.")
    #expect(sentence(to: .anyEndpoint, port: one, direction: .incoming)
        == "Blocks incoming connections to Slack on port 8443.")
}

@Test func aTemporaryRuleSaysWhenItEnds() throws {
    let slack = try hosts("slack.com")
    #expect(sentence(to: slack, duration: .lasting("one hour")) == "Blocks Slack from slack.com for one hour.")
    #expect(sentence(.privacy(.hide), to: slack, duration: .lasting("one hour"))
        == "Hides connections from Slack to slack.com on the Map and in history for one hour.")
    let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 9)))
    let today = now.addingTimeInterval(3_600)
    let later = now.addingTimeInterval(86_400 * 3)
    #expect(sentence(to: slack, duration: .until(today), now: now)
        == "Blocks Slack from slack.com until \(today.formatted(date: .omitted, time: .shortened)).")
    #expect(sentence(to: slack, duration: .until(later), now: now)
        == "Blocks Slack from slack.com until \(later.formatted(date: .abbreviated, time: .shortened)).")
}

@Test func theAppIsNamedWithItsHelper() throws {
    let app = ProcessIdentity.developerID(try SignedCodeIdentity(teamIdentifier: "TEAM", signingIdentifier: "app"))
    let helper = ProcessIdentity.developerID(try SignedCodeIdentity(teamIdentifier: "TEAM", signingIdentifier: "helper"))
    let name: (ProcessIdentity) -> String = { $0 == app ? "Slack" : "Slack Helper" }
    #expect(Language.application(.anyProcess, name: name) == "any app")
    #expect(Language.application(.exact(app), name: name) == "Slack")
    #expect(Language.application(.appViaHelper(app: app, helper: helper), name: name) == "Slack via Slack Helper")
}

@Test func aBlocklistRuleNamesItsBlocklist() throws {
    let rule = try Rule(
        id: UUID(), lineageID: UUID(), revision: 1, action: .filter(.deny), priority: .blocklistDeny,
        process: .anyProcess, destination: hosts("ads.test"), transportProtocol: .anySupportedProtocol,
        port: nil, direction: .bidirectional, owner: .authorizedUser, flags: [.sourceManaged],
        source: .blocklist(sourceID: UUID()), createdAt: Date(), modifiedAt: Date()
    )
    let named = Language.sentence(rule, application: "any app", blocklistName: "Ads")
    // The name is wrapped in marks that keep its text direction to itself.
    #expect(named.filter { $0 != "\u{2068}" && $0 != "\u{2069}" } == "Blocks servers in the blocklist “Ads”.")
    #expect(Language.sentence(rule, application: "any app") == "Blocks servers in a blocklist.")
}
