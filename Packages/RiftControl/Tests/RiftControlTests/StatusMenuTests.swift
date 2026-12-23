import Foundation
import RiftCore
import RiftIPC
import Testing
@testable import RiftControl

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let work = StatusMenu.Profile(id: UUID(), name: "Work")

private func healthy(_ mode: OperationMode?, waiting: Int = 0) -> ProtectionStatus {
    ProtectionStatus.resolve(ProtectionInputs(
        lifecycle: .enabled, controller: .connected(.ready), filterServiceConfirmed: true,
        hasActivePolicy: true, desiredKnown: true, rulesMatchDesired: true, mode: mode, waitingPrompts: waiting
    ))
}

/// The real suffix list ships in the app, so these tests bring a small one.
private func menu(_ state: StatusMenu.State) -> StatusMenu {
    StatusMenu(state, now: now, suffixes: PublicSuffixList("com\n"))
}

/// The titles without the invisible marks that keep a name's direction apart.
private func plain(_ text: String?) -> String? {
    text.map { String($0.unicodeScalars.filter { !["\u{2068}", "\u{2069}"].contains($0) }) }
}

private extension StatusMenu {
    var titles: [[String]] { sections.map { $0.map { plain($0.title) ?? "" } } }

    func item(_ id: String) -> Item? {
        func find(_ items: [Item]) -> Item? {
            for item in items {
                if item.id == id { return item }
                if let match = find(item.submenu) { return match }
            }
            return nil
        }
        return find(sections.flatMap { $0 })
    }
}

private func blocked(_ id: String, app: String = "Slack", server: String = "slack.com") -> StatusMenu.BlockedConnection {
    StatusMenu.BlockedConnection(id: id, app: app, server: server, canAllow: true)
}

@Test func anOrdinaryMenuHasOnlyWhatIsAlwaysThere() {
    let menu = menu(StatusMenu.State(status: healthy(.alert), mode: .alert))
    #expect(menu.titles == [
        ["Asking about connections without a rule"], ["Mode"], ["Recently Blocked"], ["Open Rift", "Settings…"], ["Quit Rift"],
    ])
    #expect(menu.item("status")?.isEnabled == false)
    #expect(menu.item("blocked")?.isEnabled == false)
}

@Test func theFullMenuKeepsItsOrder() {
    var state = StatusMenu.State(status: ProtectionStatus.resolve(ProtectionInputs(lifecycle: .disabled)), mode: .alert)
    state.profiles = [work]
    state.waitingConnections = 3
    state.appsToReview = 8
    state.recentlyBlocked = [blocked("a")]
    state.temporaryRules = [.init(id: UUID(), action: .filter(.allow), app: "Slack", server: "slack.com", expiresAt: now + 60)]
    state.isLocked = true
    #expect(menu(state).titles == [
        ["The filter is off", "Turn On Filter"],
        ["Mode", "Profile"],
        ["Review 3 Waiting Connections", "Review 8 Apps", "Recently Blocked", "Temporary Rules"],
        ["Unlock Configuration…"],
        ["Open Rift", "Settings…"],
        ["Quit Rift"],
    ])
}

@Test func aProblemOffersOneFixAndAnythingElseNone() {
    func fix(_ inputs: ProtectionInputs) -> StatusMenu.Command? {
        menu(StatusMenu.State(status: ProtectionStatus.resolve(inputs), mode: .alert)).item("fix")?.command
    }
    #expect(fix(ProtectionInputs(lifecycle: .disabled)) == .fix(.turnOnFilter))
    #expect(fix(ProtectionInputs(lifecycle: .disabled, isOffInSystemSettings: true)) == .fix(.openSystemSettings))
    #expect(fix(ProtectionInputs(lifecycle: .notInstalled)) == .fix(.setUp))
    #expect(fix(ProtectionInputs(lifecycle: .awaitingApproval)) == .fix(.openSystemSettings))
    #expect(fix(ProtectionInputs(lifecycle: .denied(message: "No."))) == .fix(.openSystemSettings))
    #expect(fix(ProtectionInputs(lifecycle: .failed(message: "No."))) == .fix(.showStatus))
    #expect(fix(ProtectionInputs(lifecycle: .enabled, controller: .unreachable)) == .fix(.tryAgain))
    #expect(fix(ProtectionInputs(lifecycle: .enabled)) == nil)
    #expect(fix(ProtectionInputs()) == nil)
    for mode: OperationMode in [.alert, .silentAllow, .silentDeny] {
        #expect(menu(StatusMenu.State(status: healthy(mode), mode: mode)).item("fix") == nil)
    }
}

@Test func pausedRulesOfferToResume() {
    let menu = menu(StatusMenu.State(status: healthy(.filterOff), mode: .filterOff))
    #expect(menu.titles.first == ["Rules are paused", "Resume Rules"])
    #expect(menu.item("fix")?.command == .fix(.resumeRules))
}

@Test func waitingConnectionsAreMentionedOnce() {
    var state = StatusMenu.State(status: healthy(.alert, waiting: 3), mode: .alert)
    state.waitingConnections = 3
    #expect(menu(state).titles.first == ["Asking about connections without a rule"])
    #expect(menu(state).item("waiting")?.title == "Review 3 Waiting Connections")
    #expect(menu(state).item("waiting")?.command == .reviewWaiting)
    state.waitingConnections = 1
    state.appsToReview = 1
    #expect(menu(state).item("waiting")?.title == "Review 1 Waiting Connection")
    #expect(menu(state).item("review")?.title == "Review 1 App")
}

@Test func theCurrentModeAndProfileAreChecked() {
    var state = StatusMenu.State(status: healthy(.silentDeny), mode: .silentDeny)
    state.profiles = [work, .init(id: UUID(), name: "Home")]
    state.activeProfileID = work.id
    let checked = menu(state).sections.flatMap { $0 }.flatMap(\.submenu).filter(\.isChecked)
    #expect(checked.map(\.command) == [.setMode(.silentDeny), .setProfile(work.id)])
    #expect(menu(state).item("mode")?.submenu.map(\.title) == OperationMode.choices.map(\.displayName))
    state.activeProfileID = nil
    #expect(menu(state).item("profile.none")?.isChecked == true)
}

@Test func anUnknownModeChecksNothing() {
    let status = ProtectionStatus.resolve(ProtectionInputs(lifecycle: .enabled, configurationUnreadable: true))
    var state = StatusMenu.State(status: status, mode: nil)
    state.isReady = false
    let modes = menu(state).item("mode")?.submenu ?? []
    #expect(modes.count == OperationMode.choices.count)
    #expect(modes.allSatisfy { !$0.isChecked && !$0.isEnabled })
}

@Test func theLockLeavesOnlyWhatChangesNothing() {
    var state = StatusMenu.State(status: healthy(.filterOff), mode: .filterOff)
    state.profiles = [work]
    state.waitingConnections = 1
    state.recentlyBlocked = [blocked("a")]
    state.temporaryRules = [.init(id: UUID(), action: .filter(.allow), app: "Slack", server: "slack.com", expiresAt: now + 60)]
    #expect(menu(state).item("unlock") == nil)
    state.isLocked = true
    func enabled(_ items: [StatusMenu.Item]) -> [StatusMenu.Command] {
        items.flatMap { ($0.isEnabled ? [$0.command].compactMap { $0 } : []) + enabled($0.submenu) }
    }
    #expect(enabled(menu(state).sections.flatMap { $0 }) == [
        .reviewWaiting, .showConnection("a"), .unlock, .openRift, .openSettings, .quit,
    ])
}

@Test func recentlyBlockedNamesTheAppAndServer() {
    var state = StatusMenu.State(status: healthy(.alert), mode: .alert)
    let long = "a-very-long-label.another-long-label.edge.tracker.example.com"
    state.recentlyBlocked = [blocked("a"), blocked("b", app: "Safari", server: long)]
    let items = menu(state).item("blocked")?.submenu ?? []
    #expect(items.map { plain($0.title) } == ["Slack: slack.com", "Safari: …edge.tracker.example.com"])
    #expect(plain(items.last?.help) == "Safari: \(long)")
    #expect(items.first?.submenu.map(\.title) == ["Allow for 5 Minutes", "Show in Rift"])
    #expect(items.first?.submenu.map(\.command) == [.allowForFiveMinutes("a"), .showConnection("a")])
}

@Test func recentlyBlockedFollowsItsLimit() {
    var state = StatusMenu.State(status: healthy(.alert), mode: .alert)
    state.recentlyBlocked = (0..<12).map { blocked("\($0)") }
    #expect(menu(state).item("blocked")?.submenu.count == 5)
    state.recentlyBlockedLimit = 0
    #expect(menu(state).item("blocked") == nil)
}

@Test func recentlyBlockedSaysWhenThereIsNoHistoryToShow() {
    var state = StatusMenu.State(status: healthy(.alert), mode: .alert)
    state.recordsHistory = false
    #expect(menu(state).item("blocked")?.submenu.map(\.command) == [.showHistorySettings])
    state.recentlyBlocked = [blocked("a")]
    #expect(menu(state).item("blocked.history") == nil)
}

@Test func aConnectionWithNoPossibleRuleCanOnlyBeShown() {
    var state = StatusMenu.State(status: healthy(.alert), mode: .alert)
    state.recentlyBlocked = [.init(id: "a", app: "Slack", server: "slack.com", canAllow: false)]
    #expect(menu(state).item("blocked.a.allow")?.isEnabled == false)
    #expect(menu(state).item("blocked.a.show")?.isEnabled == true)
}

@Test func aDisguisedOrLongNameStaysReadable() {
    var state = StatusMenu.State(status: healthy(.alert), mode: .alert)
    state.recentlyBlocked = [
        blocked("a", app: "Sl\u{202E}ack"), blocked("b", app: String(repeating: "x", count: 200)),
    ]
    let titles = menu(state).item("blocked")?.submenu.compactMap { plain($0.title) } ?? []
    #expect(!titles[0].contains("\u{202E}"))
    #expect(titles[1].count == 40 + ": slack.com".count)
}

@Test func temporaryRulesShowTheirActionAndTimeLeft() {
    var state = StatusMenu.State(status: healthy(.alert), mode: .alert)
    let id = UUID()
    state.temporaryRules = [
        .init(id: id, action: .filter(.allow), app: "Slack", server: "slack.com", expiresAt: now + 42 * 60),
        .init(id: UUID(), action: .filter(.deny), app: "Safari", server: "example.com", expiresAt: now - 1),
    ]
    let items = menu(state).item("temporary")?.submenu ?? []
    #expect(items.map { plain($0.title) } == ["Allow Slack: slack.com"])
    #expect(items.first?.submenu.map(\.command) == [.makeRulePermanent(id), .removeRule(id)])
    state.temporaryRules.removeFirst()
    #expect(menu(state).item("temporary") == nil)
}

@Test func theTimeLeftRoundsUp() {
    let english = Locale(identifier: "en")
    func left(_ seconds: TimeInterval) -> String { StatusMenu.timeLeft(until: now + seconds, now: now, locale: english) }
    #expect(left(0.4) == "1 second left")
    #expect(left(59) == "59 seconds left")
    #expect(left(61) == "2 minutes left")
    #expect(left(3_600) == "1 hour left")
    #expect(left(86_400) == "1 day left")
}

@Test func aRuleForSeveralServersGivesTheirNumber() throws {
    func rule(_ destination: DestinationCondition, expiresAt: Date?) throws -> Rule {
        try Rule(
            id: UUID(), lineageID: UUID(), revision: 1, action: .filter(.allow), priority: .normal, process: .anyProcess,
            destination: destination, transportProtocol: .tcp, port: nil, direction: .outgoing, owner: .authorizedUser,
            expiresAt: expiresAt, isEnabled: true, createdAt: now, modifiedAt: now
        )
    }
    let names = try ["a.example.com", "b.example.com"].map { try DomainName($0) }
    let several = StatusMenu.TemporaryRule(try rule(.exactHostnameSet(names), expiresAt: now + 60), app: "Slack")
    #expect(several?.server == "2 servers")
    let one = StatusMenu.TemporaryRule(try rule(.domainSet([DomainName("slack.com")]), expiresAt: now + 60), app: "Slack")
    #expect(one?.server == "slack.com and subdomains")
    #expect(StatusMenu.TemporaryRule(try rule(.anyEndpoint, expiresAt: nil), app: "Slack") == nil)
}

@Test func everyItemHasItsOwnIdentity() {
    var state = StatusMenu.State(status: healthy(.filterOff), mode: .filterOff)
    state.profiles = [work]
    state.waitingConnections = 1
    state.appsToReview = 1
    state.recentlyBlocked = [blocked("a"), blocked("b")]
    state.isLocked = true
    func ids(_ items: [StatusMenu.Item]) -> [String] { items.flatMap { [$0.id] + ids($0.submenu) } }
    let all = ids(menu(state).sections.flatMap { $0 })
    #expect(Set(all).count == all.count)
}
