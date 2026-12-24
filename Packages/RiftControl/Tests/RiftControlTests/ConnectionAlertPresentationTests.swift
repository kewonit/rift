import Foundation
@testable import RiftControl
import RiftCore
import RiftIPC
import Testing

private let slack = ProcessIdentity.developerID(
    try! SignedCodeIdentity(teamIdentifier: "BQR82RBBHL", signingIdentifier: "com.tinyspeck.slackmacgap")
)
private let suffixes = PublicSuffixList("com\nru")
private let hash = try! CodeDigest(hex: String(repeating: "ab", count: 32), expectedByteCount: 32)
private let cdHash = try! CodeDigest(hex: String(repeating: "cd", count: 20), expectedByteCount: 20)

private func prompt(
    app: ProcessIdentity? = slack,
    helper: ProcessIdentity? = nil,
    host: String? = "wss-primary.slack.com",
    direction: TrafficDirection = .outgoing,
    owner: FlowOwner = .user(uid: 501),
    hasEndpoint: Bool = true,
    cohort: UInt16 = 1,
    path: String? = nil
) throws -> PromptRequest {
    PromptRequest(
        nonce: UUID(), providerEpoch: UUID(), lineageID: UUID(), generation: 1, flowID: UUID(),
        observedAt: Date(timeIntervalSince1970: 0), cohortCount: cohort, owner: owner,
        appIdentity: app, processIdentity: helper ?? app, direction: direction, transportProtocol: .tcp,
        endpoint: hasEndpoint ? Endpoint(
            address: try IPAddress("203.0.113.5"), port: 4_070, hostname: try host.map(DomainName.init),
            hostnameCoverage: host == nil ? .absent : .observed, classes: [], interfaceSnapshotGeneration: 0
        ) : nil,
        winningRuleID: nil, affectingRuleIDs: [],
        processes: path.flatMap { FlowProcessDetails(process: ObservedProcess(processID: 1, executablePath: $0), app: nil) }
    )
}

/// The sentence without the invisible marks the sanitizer wraps names in.
private func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
}

private func question(_ prompt: PromptRequest, resolved: String? = "Slack") -> String {
    plain(ConnectionAlertPresentation.question(
        application: ConnectionAlertPresentation.applicationName(for: prompt, resolved: resolved),
        server: ConnectionAlertPresentation.server(for: prompt), direction: prompt.direction
    ))
}

// MARK: Question

@Test func theQuestionNamesTheAppAndTheServerWithoutAPort() throws {
    #expect(question(try prompt()) == "Allow Slack to connect to wss-primary.slack.com?")
    #expect(question(try prompt(host: nil)) == "Allow Slack to connect to 203.0.113.5?")
    #expect(question(try prompt(hasEndpoint: false)) == "Allow Slack to connect to an unknown server?")
}

@Test func anIncomingQuestionNeverNamesAnAddress() throws {
    // The request carries this Mac's side, not who is connecting.
    #expect(question(try prompt(host: nil, direction: .incoming)) == "Allow incoming connections to Slack?")
}

@Test func codeWithoutABundleIsKnownByItsFileName() throws {
    let unsigned = ProcessIdentity.unsigned(normalizedPath: "/usr/local/bin/sync-tool", fileHash: hash)
    #expect(question(try prompt(app: unsigned), resolved: nil).hasPrefix("Allow sync-tool to"))
    #expect(question(try prompt(app: .adHoc(cdHash: cdHash), path: "/opt/homebrew/bin/wget"), resolved: nil)
        .hasPrefix("Allow wget to"))
    #expect(question(try prompt(app: nil), resolved: nil).hasPrefix("Allow an unknown app to"))
    #expect(question(try prompt(), resolved: nil).hasPrefix("Allow com.tinyspeck.slackmacgap to"))
}

@Test func aLongAppNameCantPushTheServerAway() throws {
    let name = String(repeating: "Very Long Name ", count: 20)
    for resolved in [name, DisplaySanitizer.plainText(name)] {
        let shown = plain(ConnectionAlertPresentation.applicationName(for: try prompt(), resolved: resolved))
        #expect(shown.count == 40)
        #expect(shown.hasSuffix("…"))
        #expect(!shown.contains("�"))
    }
}

@Test func aServerThatDoesntFitKeepsItsRegisteredDomain() {
    let name = "accounts.google.com.sign-in.security-check.evil-site.ru"
    func fitted(_ width: Int) -> String {
        ConnectionAlertPresentation.fittedServer(name, suffixes: suffixes) { $0.count <= width }
    }
    #expect(fitted(60) == name)
    #expect(fitted(48) == "…google.com.sign-in.security-check.evil-site.ru")
    #expect(fitted(30) == "…security-check.evil-site.ru")
    #expect(fitted(5) == "…evil-site.ru")
    #expect(ConnectionAlertPresentation.fittedServer("2001:db8::1") { _ in false } == "2001:db8::1")
}

@Test func aNameThatFitsDoesntBreakAtAHyphen() {
    #expect(ConnectionAlertPresentation.unbroken("…sign-in.evil-site.ru") == "…\u{2060}sign-\u{2060}in.evil-\u{2060}site.ru")
}

// MARK: Signer

@Test func theSignerIsNamedWhenNothingIsWrongWithTheSignature() throws {
    func sentence(_ prompt: PromptRequest, _ name: String? = nil) -> String? {
        ConnectionAlertPresentation.signerSentence(for: prompt, signerName: name).map(plain)
    }
    #expect(sentence(try prompt(), "Slack Technologies, Inc.") == "Signed by Slack Technologies, Inc.")
    #expect(sentence(try prompt(), "Google LLC") == "Signed by Google LLC.")
    #expect(sentence(try prompt()) == "Signed by an identified developer.")
    #expect(sentence(try prompt(host: "xn--pple-43d.com")) != nil)
    #expect(sentence(try prompt(app: .unsigned(normalizedPath: "/bin/x", fileHash: hash))) == nil)
    // A signed app doesn't vouch for its unsigned helper.
    #expect(sentence(try prompt(helper: .adHoc(cdHash: cdHash)), "Slack Technologies, Inc.") == nil)
}

@Test func theDeveloperComesFromTheCertificateOfTheSameTeam() {
    let name = "Developer ID Application: Slack Technologies, Inc. (BQR82RBBHL)"
    #expect(CodeSignerName.developer(commonName: name, team: "BQR82RBBHL") == "Slack Technologies, Inc.")
    #expect(CodeSignerName.developer(commonName: name, team: "OTHERTEAM1") == nil)
    #expect(CodeSignerName.developer(commonName: "Slack Technologies, Inc.", team: "BQR82RBBHL") == nil)
    #expect(CodeSignerName.developer(commonName: "Developer ID Application:  (BQR82RBBHL)", team: "BQR82RBBHL") == nil)
}

// MARK: Details

private func details(_ prompt: PromptRequest, country: String? = nil, signerName: String? = nil) -> [String: String] {
    Dictionary(uniqueKeysWithValues: ConnectionAlertDetailRows.rows(for: prompt, country: country, signerName: signerName)
        .map { ($0.title, plain($0.value)) })
}

@Test func detailsListTheConnectionAndTheApp() throws {
    let rows = details(
        try prompt(cohort: 3, path: "/Applications/Slack.app/Contents/MacOS/Slack"),
        country: "United States", signerName: "Slack Technologies, Inc."
    )
    #expect(rows == [
        "Server": "wss-primary.slack.com", "Address": "203.0.113.5", "Port": "4070 (TCP)",
        "Country": "United States", "Connections": "3", "Path": "/Applications/Slack.app/Contents/MacOS/Slack",
        "Signed by": "Slack Technologies, Inc. (BQR82RBBHL)",
    ])
}

@Test func detailsSayWhatAnAddressWithoutANameMeans() throws {
    #expect(details(try prompt(host: nil))["Server"]
        == "No name, only an address. Rules and blocklists that use names don’t apply.")
}

@Test func incomingDetailsCallTheAddressThisMac() throws {
    let rows = details(try prompt(host: nil, direction: .incoming), country: "United States")
    #expect(rows["This Mac"] == "203.0.113.5")
    #expect(rows["Server"] == nil && rows["Address"] == nil && rows["Country"] == nil)
}

@Test func detailsNameBothSignersWhenAHelperConnects() throws {
    let helper = ProcessIdentity.unsigned(normalizedPath: "/tmp/updater", fileHash: hash)
    let rows = details(try prompt(helper: helper), signerName: "Slack Technologies, Inc.")
    #expect(rows["App signed by"] == "Slack Technologies, Inc. (BQR82RBBHL)")
    #expect(rows["Helper signature"] == "None. A rule for it stops working when it’s updated.")
    #expect(rows["Helper signed by"] == nil)
}

@Test func detailsSayWhenThereIsNoSignature() throws {
    let unsigned = details(try prompt(app: .unsigned(normalizedPath: "/bin/x", fileHash: hash)))
    #expect(unsigned["Signature"] == "None. A rule for it stops working when it’s updated.")
    #expect(unsigned["Signed by"] == nil)
    let adHoc = details(try prompt(app: .adHoc(cdHash: cdHash)))
    #expect(adHoc["Signed by"] == "Only itself (ad hoc). A rule for it stops working when it’s updated.")
}

// MARK: Developer

@Test func everythingTheDeveloperSaysIsShownAndSanitized() throws {
    #expect(ConnectionAlertPresentation.developerSays([]) == nil)
    let long = String(repeating: "word ", count: 119) + "end"
    let text = try #require(ConnectionAlertPresentation.developerSays([long, "Calls stop.\u{202E}"]))
    #expect(plain(text) == "The developer says: “\(long)”\n“Calls stop.�”")
}

// MARK: Request

@Test func anAnswerForTheSameAppLeavesOutWarnedConnections() throws {
    let other = ProcessIdentity.developerID(try SignedCodeIdentity(teamIdentifier: "OTHER", signingIdentifier: "other"))
    let same = try prompt(host: "files.slack.com")
    let others = try [
        same,
        prompt(app: other),
        prompt(direction: .incoming),
        prompt(host: "xn--pple-43d.com"),
        prompt(helper: .adHoc(cdHash: cdHash)),
    ]
    #expect(try prompt().sameApp(in: others).map(\.nonce) == [same.nonce])
    // Each connection from an unsigned app needs its own answer.
    let unsigned = ProcessIdentity.unsigned(normalizedPath: "/bin/x", fileHash: hash)
    #expect(try prompt(app: unsigned).sameApp(in: [prompt(app: unsigned)]).isEmpty)
    #expect(try prompt(app: nil).sameApp(in: [prompt(app: nil)]).isEmpty)
}

@Test func onlySystemProcessesNeedConfirmation() throws {
    #expect(try prompt(owner: .system).needsSystemConfirmation)
    #expect(try !prompt().needsSystemConfirmation)
}

@Test func onlyAnOutgoingNameHasADomain() throws {
    #expect(try prompt().registeredDomain(suffixes: suffixes)?.ascii == "slack.com")
    #expect(try prompt(host: nil).registeredDomain(suffixes: suffixes) == nil)
    #expect(try prompt(host: nil).contactDomain == nil)
    #expect(try prompt(direction: .incoming).registeredDomain(suffixes: suffixes) == nil)
    #expect(try prompt(direction: .incoming).contactDomain == nil)
}

@Test func aWaitingConnectionReadsAsOneLine() {
    #expect(ConnectionAlertPresentation.waitingTitle(application: "Mail", server: "imap.gmail.com", direction: .outgoing)
        == "Mail to imap.gmail.com")
    #expect(ConnectionAlertPresentation.waitingTitle(application: "Mail", server: nil, direction: .incoming)
        == "Incoming connections to Mail")
}
