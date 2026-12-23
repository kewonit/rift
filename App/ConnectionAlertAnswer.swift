import AppKit
import Observation
import RiftControl
import RiftCore
import RiftIPC

/// One alert's choices and what became of its answer.
@MainActor
@Observable
final class ConnectionAlertAnswer {
    enum ActiveProfile: Equatable {
        case loading
        case none
        case active(PolicyProfile)
        case failed

        /// Without a known profile, a rule could land in the wrong one.
        var isResolved: Bool { self != .loading && self != .failed }

        var profile: PolicyProfile? {
            guard case .active(let profile) = self else { return nil }
            return profile
        }
    }

    struct Message: Equatable {
        let text: String
        var isProblem = false
    }

    var choices = ConnectionAlertChoices.narrowest
    var profileChoice = AlertProfileChoice.current
    var note = ""
    var systemConfirmed = false {
        didSet { if !systemConfirmed { choices.lifetime = .once } }
    }
    var answersSameApp = false

    private(set) var activeProfile = ActiveProfile.loading
    /// The answer on its way to the filter.
    private(set) var sending: FilterAction?
    /// The answer arrived, so the alert waits for its connection to go.
    private(set) var isDelivered = false
    private(set) var message: Message?

    /// The name and icon from the app's verified bundle.
    private(set) var artwork: ApplicationArtwork?
    private(set) var signerName: String?
    private(set) var developerPolicy: InternetAccessPolicy?
    private(set) var isFirstContact = false

    @ObservationIgnored private var presentedAt = Date()
    @ObservationIgnored private let controller: ControlPlaneController
    @ObservationIgnored private let artworkStore: ApplicationArtworkStore

    init(prompt: PromptRequest, controller: ControlPlaneController, artworkStore: ApplicationArtworkStore) {
        self.controller = controller
        self.artworkStore = artworkStore
        artwork = prompt.application.flatMap { artworkStore.cachedArtworkIfAvailable(for: $0) }
    }

    /// Once answered, an alert stays as it is until its connection is gone.
    var isAnswered: Bool { sending != nil || isDelivered }

    /// Remember as it applies right now. A choice made before the
    /// configuration was locked no longer counts, and no longer shows.
    func lifetime(for prompt: PromptRequest) -> AlertLifetime {
        lastingAvailable(for: prompt) ? choices.lifetime : .once
    }

    /// Only This Time never covers more than this server.
    func destination(for prompt: PromptRequest) -> AlertDestinationChoice {
        lifetime(for: prompt) == .once ? .exact : choices.destination
    }

    var noteFits: Bool {
        choices.lifetime == .once || note.unicodeScalars.count <= PolicyLimits.maximumNotesScalars
    }

    /// Whether Remember can be anything but Only This Time.
    func lastingAvailable(for prompt: PromptRequest) -> Bool {
        ConnectionAlertPresentation.allowsLastingChoice(
            canCreateRule: prompt.endpoint != nil && prompt.application != nil && activeProfile.isResolved,
            needsSystemConfirmation: prompt.needsSystemConfirmation,
            systemConfirmed: systemConfirmed,
            configurationLocked: ConfigurationLock.shared.isLocked
        )
    }

    // MARK: Loading

    func start(_ prompt: PromptRequest) async {
        presentedAt = Date()
        await loadActiveProfile(prompt)
    }

    func loadActiveProfile(_ prompt: PromptRequest) async {
        activeProfile = .loading
        choices.lifetime = .once
        let stored = AlertStoredDefaults(.standard)
        profileChoice = stored.profile
        do {
            var profile = try await controller.policyPresentation().profile
#if DEBUG
            if controller.isUIFixture { profile = try AlertFixture.activeProfile() }
#endif
            guard !Task.isCancelled else { return }
            activeProfile = profile.map { .active($0) } ?? .none
            if profile == nil { profileChoice = .all }
        } catch {
            guard !Task.isCancelled else { return }
            activeProfile = .failed
        }
        choices = .starting(
            warned: prompt.isWarned, lastingAvailable: lastingAvailable(for: prompt),
            domainAvailable: prompt.registeredDomain != nil, stored: stored
        )
    }

    /// The app's name, icon and signer, and what its developer says.
    func loadApplication(_ identity: ProcessIdentity?) async {
        guard let identity else { return }
        let found = await artworkStore.artwork(for: identity)
        guard !Task.isCancelled else { return }
        artwork = found
#if DEBUG
        if controller.isUIFixture {
            signerName = AlertFixture.signerName(for: identity)
            developerPolicy = AlertFixture.developerPolicy
            return
        }
#endif
        if let bundle = await artworkStore.verifiedBundle(for: identity) {
            let name = await Task.detached(priority: .userInitiated) {
                CodeSignerName.read(bundle: bundle.url, identity: identity)
            }.value
            guard !Task.isCancelled else { return }
            signerName = name
        }
        let policy = await DeveloperPolicyStore.shared.policy(for: identity, artworkStore: artworkStore)
        guard !Task.isCancelled else { return }
        developerPolicy = policy
    }

    /// Whether history on this Mac has never seen the app reach this domain.
    /// False when history is off or too young to say.
    func loadFirstContact(_ prompt: PromptRequest) async {
#if DEBUG
        if controller.isUIFixture { isFirstContact = AlertFixture.isFirstContact }
#endif
        guard controller.persistentHistoryEnabled, let history = controller.history,
              let domain = prompt.contactDomain, let identity = prompt.application else { return }
        let first = try? await history.isFirstContact(
            app: identity, domain: domain, before: prompt.observedAt, excluding: prompt.flowID
        )
        guard !Task.isCancelled else { return }
        isFirstContact = first == true
    }

    // MARK: Answering

    /// Answers from a button. A key counts only once the alert has been on
    /// screen for a second.
    func answer(_ action: FilterAction, to prompt: PromptRequest, sameApp: [PromptRequest], fromKey: Bool) {
        if fromKey, !ConnectionAlertKey.isAccepted(at: Date(), presentedAt: presentedAt) { return }
        guard !isAnswered, Date() < prompt.answerDeadline, noteFits else { return }
        let lasting = lifetime(for: prompt) != .once
        var profileID: UUID?
        if lasting, profileChoice == .current {
            guard let profile = activeProfile.profile else {
                choices.lifetime = .once
                message = Message(text: String(localized: "The active profile changed. Choose again."), isProblem: true)
                return
            }
            profileID = profile.id
        }
        sending = action
        message = nil
        // While this answer is on its way, Rift doesn't answer Block for it.
        PromptPanelController.shared.answering.insert(prompt.nonce)
        Task {
            if lasting {
                await saveRule(action, for: prompt, profileID: profileID)
            } else {
                await answerOnce(action, to: prompt, sameApp: sameApp)
            }
            sending = nil
            if !isDelivered {
                PromptPanelController.shared.answering.remove(prompt.nonce)
            }
        }
    }

    private func answerOnce(_ action: FilterAction, to prompt: PromptRequest, sameApp: [PromptRequest]) async {
        do {
            try await controller.answerOnce(prompt, action: action)
            isDelivered = true
            if answersSameApp {
                for other in sameApp { try? await controller.answerOnce(other, action: action) }
            }
            remember(prompt)
        } catch {
            message = Message(text: String(localized: "Rift couldn’t send your answer. Try again."), isProblem: true)
        }
    }

    private func saveRule(_ action: FilterAction, for prompt: PromptRequest, profileID: UUID?) async {
        do {
            let result = try await controller.answerWithRule(
                prompt, action: action, duration: choices.lifetime.duration, profileID: profileID,
                destinationScope: choices.destination.ruleScope, allowSystemOwner: systemConfirmed, note: note
            )
            isDelivered = true
            remember(prompt)
            message = Message(text: result.message, isProblem: result.requiresAttention)
            // The rule may not reach the filter before the deadline. Answering
            // this connection too means your choice still applies to it.
            if result.requiresAttention { try? await controller.answerOnce(prompt, action: action) }
            let sentence = RulePlainLanguage.change(
                action: action, application: applicationName(for: prompt), destination: coveredServer(for: prompt),
                port: nil, incoming: prompt.direction == .incoming, lasting: choices.lifetime.phrase
            )
            controller.actionResults.post(
                result.requiresAttention ? "\(sentence) \(result.message)" : sentence,
                tone: result.requiresAttention ? .pending : .success,
                ruleIDs: controller.ruleChanges.plan?.affectedRuleIDs ?? [],
                offersUndo: true
            )
        } catch {
            message = Message(text: String(localized: "Rift couldn’t save the rule. Try again, or choose Only This Time."), isProblem: true)
        }
    }

    /// Feeds the "As last time" defaults.
    private func remember(_ prompt: PromptRequest) {
        let remembered = choices.remembered(
            warned: prompt.isWarned, lastingAvailable: lastingAvailable(for: prompt),
            domainAvailable: prompt.registeredDomain != nil
        )
        if let value = remembered.lifetime {
            UserDefaults.standard.set(value.rawValue, forKey: AlertDefaults.lastLifetimeKey)
        }
        if let value = remembered.destination {
            UserDefaults.standard.set(value.rawValue, forKey: AlertDefaults.lastDestinationKey)
        }
    }

    // MARK: Wording

    func applicationName(for prompt: PromptRequest) -> String {
        ConnectionAlertPresentation.applicationName(resolved: artwork?.displayName, identity: prompt.application)
    }

    /// What the developer says about this connection and the chosen scope.
    func developerExplanation(for prompt: PromptRequest) -> DeveloperExplanation? {
        let choice: InternetAccessPolicyQuery.Choice = switch destination(for: prompt) {
        case .domain: prompt.registeredDomain.map { .domain($0.ascii) } ?? .thisConnection
        case .any: .anyDestination
        case .exact, .anyPort: .thisConnection
        }
        return developerPolicy?.explanation(for: InternetAccessPolicyQuery(prompt: prompt, choice: choice))
    }

    /// What the new rule covers, as it reads in a sentence.
    private func coveredServer(for prompt: PromptRequest) -> String {
        switch choices.destination {
        case .any: return String(localized: "any server")
        case .domain:
            if let domain = prompt.registeredDomain { return RulePlainLanguage.server(.domainSet([domain])) }
        case .exact, .anyPort: break
        }
        return ConnectionAlertPresentation.server(for: prompt) ?? ""
    }
}

extension PromptRequest {
    /// The app that's connecting, or the process when no app is known.
    var application: ProcessIdentity? { appIdentity ?? processIdentity }

    var isWarned: Bool { ConnectionAlertWarnings.isWarned(self) }

    var needsSystemConfirmation: Bool { owner == .system }

    /// The domain the server's name was registered under, like `example.co.uk`
    /// for `www.example.co.uk`.
    var registeredDomain: DomainName? {
        guard direction == .outgoing, let host = endpoint?.hostname else { return nil }
        return PublicSuffixList.shared.registrableDomain(of: host)
    }

    /// The name "First connection to …" uses.
    var contactDomain: String? {
        guard direction == .outgoing else { return nil }
        return (registeredDomain ?? endpoint?.hostname)?.ascii
    }

    /// The last moment to answer: the filter's deadline, or a little before it
    /// when Rift has to answer Block for an older filter.
    @MainActor var answerDeadline: Date {
        ConnectionAlertCountdown.outcome(for: self).answerDeadline(for: self)
    }
}
