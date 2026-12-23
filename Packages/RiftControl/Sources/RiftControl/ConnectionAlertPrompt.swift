import Foundation
import RiftCore
import RiftIPC

/// What an alert works out from its request.
extension PromptRequest {
    /// The app that's connecting, or the process when no app is known.
    public var application: ProcessIdentity? { appIdentity ?? processIdentity }

    public var isWarned: Bool { !ConnectionAlertWarnings.warnings(for: self).isEmpty }

    public var needsSystemConfirmation: Bool { owner == .system }

    /// The domain the server's name was registered under, like `example.co.uk`
    /// for `www.example.co.uk`.
    public var registeredDomain: DomainName? { registeredDomain(suffixes: .shared) }

    func registeredDomain(suffixes: PublicSuffixList) -> DomainName? {
        guard direction == .outgoing, let host = endpoint?.hostname else { return nil }
        return suffixes.registrableDomain(of: host)
    }

    /// The waiting connections an Only This Time answer to this one can cover
    /// too: the same app's, in the same direction. A connection with a warning
    /// needs its own answer.
    public func sameApp(in others: [PromptRequest]) -> [PromptRequest] {
        guard let application else { return [] }
        return others.filter { $0.application == application && $0.direction == direction && !$0.isWarned }
    }

    /// The name "First connection to …" uses.
    public var contactDomain: String? {
        guard direction == .outgoing else { return nil }
        return (registeredDomain ?? endpoint?.hostname)?.ascii
    }
}
