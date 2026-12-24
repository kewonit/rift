import RiftControl
import Testing

/// The real list ships in the app, so these tests bring a small one.
private let suffixes = PublicSuffixList("com\nru\nuk\nco.uk\n")

@Test func shortNamesStayWhole() {
    #expect(ServerName.shortened("wss-primary.slack.com", maximumLength: 40, suffixes: suffixes) == "wss-primary.slack.com")
}

@Test func longNamesLoseLabelsFromTheFront() {
    let name = "ec2-3-120-44-9.telemetry.eu-central-1.example.com"
    #expect(ServerName.shortened(name, maximumLength: 40, suffixes: suffixes) == "…telemetry.eu-central-1.example.com")
    #expect(ServerName.shortened(name, maximumLength: 26, suffixes: suffixes) == "…eu-central-1.example.com")
}

@Test func theRegisteredDomainIsNeverCut() {
    let name = "a.very.long.name.international-widgets.co.uk"
    #expect(ServerName.shortened(name, maximumLength: 5, suffixes: suffixes) == "…international-widgets.co.uk")
    #expect(ServerName.shortened("international-widgets.co.uk", maximumLength: 5, suffixes: suffixes) == "international-widgets.co.uk")
}

@Test func aLookalikeStillShowsItsRealDomain() {
    let name = "accounts.google.com.sign-in.security-check.evil-site.ru"
    for limit in [10, 20, 30, 40, 50] {
        let shown = ServerName.shortened(name, maximumLength: limit, suffixes: suffixes)
        #expect(shown.hasSuffix("evil-site.ru"))
        #expect(!shown.hasPrefix("accounts.google.com"))
    }
}

@Test func addressesAreNotShortened() {
    #expect(ServerName.shortened("2001:db8:85a3::8a2e:370:7334", maximumLength: 8, suffixes: suffixes) == "2001:db8:85a3::8a2e:370:7334")
    #expect(ServerName.shortened("198.51.100.200", maximumLength: 8, suffixes: suffixes) == "198.51.100.200")
}

@Test func aNameStaysWholeWhenItsDomainIsUnknown() {
    let name = "accounts.google.com.sign-in.security-check.evil-site.ru"
    #expect(ServerName.shortened(name, maximumLength: 20, suffixes: .unavailable) == name)
}
