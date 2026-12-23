import Foundation
import RiftControl
import RiftCore
import RiftIPC
import Testing

private let wide = AlertStoredDefaults(
    lifetime: "Always", lastLifetime: "One week", destination: "This domain", lastDestination: "This domain"
)

// MARK: Starting values

@Test func aNormalAlertStartsWithTheStoredDefaults() {
    let start = ConnectionAlertChoices.starting(
        warned: false, lastingAvailable: true, domainAvailable: true, stored: wide
    )
    #expect(start == ConnectionAlertChoices(lifetime: .permanent, destination: .domain))
    let lastUsed = ConnectionAlertChoices.starting(
        warned: false, lastingAvailable: true, domainAvailable: true,
        stored: AlertStoredDefaults(lastLifetime: "One hour", lastDestination: "This destination, any port")
    )
    #expect(lastUsed == ConnectionAlertChoices(lifetime: .oneHour, destination: .anyPort))
}

@Test func aWarnedAlertStartsNarrowWhateverIsStored() {
    let stored = [wide, AlertStoredDefaults(), AlertStoredDefaults(lastLifetime: "Always", lastDestination: "This domain")]
    for value in stored {
        #expect(ConnectionAlertChoices.starting(
            warned: true, lastingAvailable: true, domainAvailable: true, stored: value
        ) == ConnectionAlertChoices(lifetime: .once, destination: .exact))
    }
}

@Test func anAlertThatCantSaveARuleStartsWithOnlyThisTime() {
    // Locked, a system process not confirmed yet, or an unresolved profile.
    let start = ConnectionAlertChoices.starting(
        warned: false, lastingAvailable: false, domainAvailable: true, stored: wide
    )
    #expect(start.lifetime == .once)
}

@Test func anAlertWithoutANameStartsWithThisServer() {
    // An address with no name, or an incoming connection.
    let start = ConnectionAlertChoices.starting(
        warned: false, lastingAvailable: true, domainAvailable: false, stored: wide
    )
    #expect(start == ConnectionAlertChoices(lifetime: .permanent, destination: .exact))
}

@Test func aWarnedAlertStartsWithTheCurrentProfile() {
    let stored = AlertStoredDefaults(profile: .all)
    #expect(AlertProfileChoice.starting(warned: true, hasActiveProfile: true, stored: stored) == .current)
    #expect(AlertProfileChoice.starting(warned: false, hasActiveProfile: true, stored: stored) == .all)
    #expect(AlertProfileChoice.starting(warned: false, hasActiveProfile: true, stored: AlertStoredDefaults()) == .current)
    for warned in [false, true] {
        #expect(AlertProfileChoice.starting(
            warned: warned, hasActiveProfile: false, stored: AlertStoredDefaults()
        ) == .all)
    }
}

// MARK: Last used

private func remembered(
    _ lifetime: AlertLifetime, _ destination: AlertDestinationChoice,
    warned: Bool = false, lasting: Bool = true, domain: Bool = true
) -> [String?] {
    let value = ConnectionAlertChoices(lifetime: lifetime, destination: destination)
        .remembered(warned: warned, lastingAvailable: lasting, domainAvailable: domain)
    return [value.lifetime?.rawValue, value.destination?.rawValue]
}

@Test func aNormalAnswerBecomesTheLastUsedOne() {
    #expect(remembered(.oneHour, .domain) == ["One hour", "This domain"])
    #expect(remembered(.permanent, .exact) == ["Always", "This destination"])
    // Only This Time makes no rule, so what it would cover doesn't count.
    #expect(remembered(.once, .domain) == ["Once", nil])
    #expect(remembered(.permanent, .any) == ["Always", nil])
    #expect(remembered(.permanent, .exact, domain: false) == ["Always", nil])
}

@Test func aWarnedAnswerOnlyRemembersWhatThePersonChanged() {
    #expect(remembered(.once, .exact, warned: true) == [nil, nil])
    #expect(remembered(.permanent, .exact, warned: true) == ["Always", nil])
    #expect(remembered(.permanent, .domain, warned: true) == ["Always", "This domain"])
}

@Test func anAnswerWithoutAChoiceIsNotRemembered() {
    #expect(remembered(.once, .exact, lasting: false) == [nil, nil])
}

@Test func storedDefaultsReadWhatSettingsSaved() throws {
    let suite = "alert-defaults-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(AlertStoredDefaults(defaults) == AlertStoredDefaults())
    defaults.set("One day", forKey: AlertDefaults.lifetimeKey)
    defaults.set("All profiles", forKey: AlertDefaults.scopeKey)
    #expect(AlertStoredDefaults(defaults) == AlertStoredDefaults(lifetime: "One day", profile: .all))
}

// MARK: Buttons and keys

@Test func blockComesBeforeAllow() {
    #expect(ConnectionAlertButton.allCases == [.block, .allow])
    #expect(ConnectionAlertButton.allCases.map(\.action) == [.deny, .allow])
    #expect(ConnectionAlertButton.allCases.map(\.title) == ["Block", "Allow"])
}

@Test func returnPressesTheDefaultButtonAndNeverAllowsAWarnedAlert() {
    #expect(ConnectionAlertButton.defaultButton(warned: false) == .allow)
    #expect(ConnectionAlertButton.defaultButton(warned: true) == .block)
    #expect(ConnectionAlertKey.return.button(warned: false, typingNote: false) == .allow)
    #expect(ConnectionAlertKey.return.button(warned: true, typingNote: false) == .block)
}

@Test func theOtherKeysAnswerTheSameWayInEveryAlert() {
    for warned in [false, true] {
        #expect(ConnectionAlertKey.escape.button(warned: warned, typingNote: false) == .block)
        #expect(ConnectionAlertKey.commandA.button(warned: warned, typingNote: false) == .allow)
        #expect(ConnectionAlertKey.commandB.button(warned: warned, typingNote: false) == .block)
    }
}

@Test func returnEscapeAndSelectAllBelongToTheNoteWhileItIsTyped() {
    for warned in [false, true] {
        #expect(ConnectionAlertKey.commandA.button(warned: warned, typingNote: true) == nil)
        #expect(ConnectionAlertKey.commandB.button(warned: warned, typingNote: true) == .block)
        #expect(ConnectionAlertKey.return.button(warned: warned, typingNote: true) == nil)
        #expect(ConnectionAlertKey.escape.button(warned: warned, typingNote: true) == nil)
    }
}

@Test func tooltipsNameEveryKeyThatPressesTheButton() {
    let names: [ConnectionAlertKey: String] = [.return: "Return", .escape: "Esc", .commandA: "⌘A", .commandB: "⌘B"]
    for warned in [false, true] {
        for button in ConnectionAlertButton.allCases {
            for (key, name) in names {
                let presses = key.button(warned: warned, typingNote: false) == button
                #expect(button.keys(warned: warned).contains(name) == presses)
            }
        }
    }
}

@Test func keysCountOnlyAfterTheAlertHasBeenUpForASecond() {
    let shown = Date(timeIntervalSince1970: 100)
    #expect(!ConnectionAlertKey.isAccepted(at: shown.addingTimeInterval(0.9), presentedAt: shown))
    #expect(ConnectionAlertKey.isAccepted(at: shown.addingTimeInterval(1), presentedAt: shown))
}

private func accepts(_ press: ConnectionAlertPress, after seconds: TimeInterval, interval: TimeInterval = 0.5) -> Bool {
    let shown = Date(timeIntervalSince1970: 100)
    return press.isAccepted(at: shown.addingTimeInterval(seconds), presentedAt: shown, doubleClickInterval: interval)
}

@Test func theSecondClickOfADoubleClickNeverAnswers() {
    #expect(!accepts(.click(count: 2), after: 0.1))
    #expect(!accepts(.click(count: 2), after: 60))
    #expect(!accepts(.click(count: 3), after: 60))
}

@Test func aClickCountsOnceADoubleClickWouldBeOver() {
    #expect(!accepts(.click(count: 1), after: 0))
    #expect(!accepts(.click(count: 1), after: 0.4))
    #expect(accepts(.click(count: 1), after: 0.5))
    // The person sets the interval in System Settings.
    #expect(!accepts(.click(count: 1), after: 0.9, interval: 1.2))
}

@Test func keysAndVoiceOverPressButtonsAfterASecond() {
    #expect(!accepts(.other, after: 0.9))
    #expect(accepts(.other, after: 1))
    #expect(accepts(.other, after: 1, interval: 5))
}

@Test func anOldClickIsNotWhatPressedTheButton() {
    #expect(ConnectionAlertPress(clickCount: 2, age: 0.01) == .click(count: 2))
    #expect(ConnectionAlertPress(clickCount: 2, age: 5) == .other)
    #expect(ConnectionAlertPress(clickCount: nil, age: 0) == .other)
}

// MARK: Menus

@Test func rememberOffersEveryLifetime() {
    #expect(AlertLifetime.allCases.map(\.menuTitle) == [
        "Only This Time", "For 5 Minutes", "For 15 Minutes", "For 1 Hour", "For 1 Day", "For 1 Week", "Always",
    ])
}

@Test func applyToSaysWhatEachChoiceCovers() {
    #expect(AlertDestinationChoice.offered(domainAvailable: true).map {
        $0.menuTitle(domain: "slack.com", incoming: false)
    } == ["This Server", "This Server, Any Port", "slack.com and Subdomains", "Any Server"])
    #expect(AlertDestinationChoice.domain.menuTitle(domain: nil, incoming: false) == "This Domain and Subdomains")
    #expect(AlertDestinationChoice.offered(domainAvailable: false).map {
        $0.menuTitle(domain: nil, incoming: true)
    } == ["This Address and Port", "This Address, Any Port", "Any Address and Port"])
}
