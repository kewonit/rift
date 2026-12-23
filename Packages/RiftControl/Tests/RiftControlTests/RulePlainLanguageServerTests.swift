import RiftControl
import RiftCore
import Testing

@Test func ruleServersReadAsPlainText() throws {
    let slack = try DomainName("slack.com")
    #expect(RulePlainLanguage.server(.domainSet([slack])) == "slack.com and subdomains")
    #expect(RulePlainLanguage.server(.exactHostnameSet([slack])) == "slack.com")
    #expect(RulePlainLanguage.server(.anyEndpoint) == "Any server")
}
