import RiftControl
import RiftCore
import AppKit
import NetworkExtension
import Observation
import OSLog
import SystemExtensions

@MainActor
@Observable
final class FilterLifecycleController: NSObject {
    private enum RequestKind: Equatable {
        case properties
        case activation
        case deactivation
    }

    private enum RetryAction {
        case activation
        case status
    }

    private static let extensionIdentifier = FilterActivationPreflight.extensionIdentifier
    private let logger = Logger(subsystem: "io.rift.firewall", category: "lifecycle")
    private var machine = LifecycleStateMachine()
    private var activeRequest: OSSystemExtensionRequest?
    private var activeRequestKind: RequestKind?
    private var retryAction: RetryAction?
    private var installedExtensionUpdateAvailable = false
    private var attemptedAutomaticUpdate = false
    private(set) var initialStatusResolved = false
    private(set) var activationPreflightFailure:
        SystemExtensionActivationPreflightFailure?
    /// `false` for a copy of Rift that macOS will never let filter, such as a
    /// build from source. There's no point asking macOS about the filter then.
    private(set) var buildCanFilter = FilterBuildCapability.canFilter()
    /// macOS approved the filter, but its configuration was never saved.
    private(set) var filterNeedsConfiguration = false
    /// The filter is switched off in System Settings › Login Items &
    /// Extensions, where only the person can turn it back on.
    private(set) var isOffInSystemSettings = false

    override init() {
        super.init()
        if buildCanFilter {
            refreshInstalledState()
        } else {
            initialStatusResolved = true
        }
    }

    var state: LifecycleState { machine.state }

    var operationInProgress: Bool {
        switch state {
        case .activating, .active, .savingFilterConfiguration, .replacing, .uninstalling:
            true
        default:
            false
        }
    }

    var shouldOfferRetry: Bool {
        buildCanFilter && initialStatusResolved && retryAction != nil && activeRequest == nil &&
            !operationInProgress && state != .awaitingApproval
    }

    /// Says what the retry button will actually do in this state.
    var retryTitle: String {
        if installedExtensionUpdateAvailable, case .failed = state { return String(localized: "Update Filter") }
        guard case .disabled = state else { return String(localized: "Try Again") }
        return filterNeedsConfiguration ? String(localized: "Finish Setup") : String(localized: "Turn On Filter")
    }

    var title: String {
        switch state {
        case .notInstalled: String(localized: "Ready to set up", bundle: RiftLocale.mainBundle)
        case .activating: String(localized: "Installing the network filter…", bundle: RiftLocale.mainBundle)
        case .awaitingApproval: String(localized: "Waiting for your approval", bundle: RiftLocale.mainBundle)
        case .active: String(localized: "Network filter installed", bundle: RiftLocale.mainBundle)
        case .savingFilterConfiguration: String(localized: "Turning on the network filter…", bundle: RiftLocale.mainBundle)
        case .enabled: String(localized: "The network filter is on", bundle: RiftLocale.mainBundle)
        case .denied: String(localized: "The filter wasn’t approved", bundle: RiftLocale.mainBundle)
        case .disabled: filterNeedsConfiguration ? String(localized: "Setup isn’t finished", bundle: RiftLocale.mainBundle) : String(localized: "The filter is turned off in macOS", bundle: RiftLocale.mainBundle)
        case .stale: String(localized: "Refreshing filter settings…", bundle: RiftLocale.mainBundle)
        case .replacing: String(localized: "Updating the network filter…", bundle: RiftLocale.mainBundle)
        case .failed: String(localized: "Rift needs attention", bundle: RiftLocale.mainBundle)
        case .uninstalling: String(localized: "Removing the network filter…", bundle: RiftLocale.mainBundle)
        }
    }

    var guidance: String {
        switch state {
        case .notInstalled:
            String(localized: "Make sure Rift is in your Applications folder. Then click Install and Enable, and approve the filter when macOS asks. All traffic is allowed until setup is done.")
        case .awaitingApproval:
            String(localized: "In System Settings, open Login Items & Extensions, choose Network Extensions, and turn on Rift. macOS may ask for an administrator’s password. Then come back here.")
        case .denied(let message), .failed(let message):
            message
        case .disabled:
            filterNeedsConfiguration
                ? String(localized: "macOS approved the filter, but Rift hasn’t finished turning it on, so connections aren’t being filtered.")
                : String(localized: "The filter was turned off outside Rift, so connections aren’t being filtered.")
        case .savingFilterConfiguration:
            String(localized: "macOS may ask whether Rift can filter network content. Choose Allow.")
        case .enabled:
            String(localized: "macOS has the Rift filter turned on.")
        default:
            String(localized: "Rift is updating the filter settings in macOS.")
        }
    }

    func installAndEnable() {
        guard activeRequest == nil, !operationInProgress else { return }
        let applicationPath = Bundle.main.bundleURL
            .resolvingSymlinksInPath().standardizedFileURL.path
        guard applicationPath.hasPrefix("/Applications/") else {
            retryAction = .activation
            transition(.fail(String(localized: "Move Rift to your Applications folder, then try again.")))
            return
        }
        activationPreflightFailure = nil
        do {
            _ = try FilterActivationPreflight.validate()
        } catch LifecycleHealthFailure.activationPreflight(let failure) {
            activationPreflightFailure = failure
            retryAction = .activation
            transition(.fail(LifecycleHealthFailure.activationPreflight(failure).message))
            return
        } catch {
            let failure = SystemExtensionActivationPreflightFailure.invalidEmbeddedBundle
            activationPreflightFailure = failure
            retryAction = .activation
            transition(.fail(LifecycleHealthFailure.activationPreflight(failure).message))
            return
        }
        retryAction = nil
        transition(.requestActivation)
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: Self.extensionIdentifier,
            queue: .main
        )
        request.delegate = self
        activeRequest = request
        activeRequestKind = .activation
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func uninstall() {
        guard activeRequest == nil, !operationInProgress else { return }
        transition(.beginUninstall)
        Task {
            do {
                try await FilterConfigurationStore.remove()
                submitDeactivation()
            } catch {
                retryAction = .status
                transition(.fail(String(localized: "macOS couldn’t prepare the filter for removal. Try again. Error code: \(sanitized(error)).")))
            }
        }
    }

    func refreshStatus() {
        guard buildCanFilter, activeRequest == nil, !operationInProgress else { return }
        refreshInstalledState()
    }

    func retrySetup() {
        guard activeRequest == nil, !operationInProgress else { return }
        switch retryAction {
        case .activation:
            installAndEnable()
        case .status:
            refreshInstalledState()
        case nil:
            break
        }
    }

    private func submitDeactivation() {
        let request = OSSystemExtensionRequest.deactivationRequest(
            forExtensionWithIdentifier: Self.extensionIdentifier,
            queue: .main
        )
        request.delegate = self
        activeRequest = request
        activeRequestKind = .deactivation
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private func refreshInstalledState() {
        retryAction = nil
        installedExtensionUpdateAvailable = false
        let request = OSSystemExtensionRequest.propertiesRequest(
            forExtensionWithIdentifier: Self.extensionIdentifier,
            queue: .main
        )
        request.delegate = self
        activeRequest = request
        activeRequestKind = .properties
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func openSystemSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.security",
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    func copyRedactedDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(redactedDiagnostics(), forType: .string)
    }

    private func redactedDiagnostics() -> String {
        [
            "Rift status report (redacted)",
            "state=\(state)",
            "activationPreflight=\(activationPreflightFailure?.rawValue ?? "none")",
            "os=\(ProcessInfo.processInfo.operatingSystemVersionString)",
            "protocol=1.0",
        ].joined(separator: "\n")
    }

    private func enableFilter() async {
        transition(.beginConfiguration)
        do {
            try await FilterConfigurationStore.save(
                extensionIdentifier: Self.extensionIdentifier
            ) { [weak self] in
                self?.transition(.configurationStale)
                self?.transition(.beginConfiguration)
            }
            refreshInstalledState()
        } catch {
            retryAction = .activation
            transition(.fail(String(localized: "macOS couldn’t turn on the filter, so connections aren’t being filtered. Try again. Error code: \(sanitized(error)).")))
        }
    }

    private func sanitized(_ error: Error) -> String {
        let value = error as NSError
        return "\(value.domain) (\(value.code))"
    }

    private func reconciledState(
        for observations: [InstalledExtensionObservation]
    ) async -> LifecycleState {
        guard !observations.isEmpty else { return .notInstalled }
        let current = observations.filter { !$0.uninstalling }
        guard !current.isEmpty else { return .uninstalling }
        guard current.count == 1 else {
            return failed(.ambiguousInstalledExtension)
        }
        let observation = current[0]
        guard observation.identity.bundleIdentifier == Self.extensionIdentifier else {
            return failed(.installedExtensionMismatch)
        }
        if observation.uninstalling { return .uninstalling }
        if observation.awaitingApproval { return .awaitingApproval }

        let expected: ExtensionIdentity
        do {
            expected = try FilterActivationPreflight.embeddedIdentity()
        } catch let failure as LifecycleHealthFailure {
            return failed(failure)
        } catch {
            return failed(.invalidEmbeddedExtension)
        }
        guard observation.identity == expected else {
            installedExtensionUpdateAvailable = permitsReplacement(
                existing: observation.identity, incoming: expected
            )
            return failed(installedExtensionUpdateAvailable ? .installedExtensionOutdated : .installedExtensionMismatch)
        }
        filterNeedsConfiguration = false
        isOffInSystemSettings = !observation.enabled
        guard observation.enabled else { return .disabled }

        let manager = NEFilterManager.shared()
        do {
            try await manager.loadFromPreferences()
        } catch {
            return .failed(
                message: String(localized: "Rift couldn’t check the filter’s status with macOS. Try again. Error code: \(sanitized(error)).")
            )
        }
        guard manager.isEnabled else {
            filterNeedsConfiguration = manager.providerConfiguration == nil
            return .disabled
        }
        guard let configuration = manager.providerConfiguration else {
            return failed(.providerConfigurationMismatch)
        }
        guard configuration.filterDataProviderBundleIdentifier
                == Self.extensionIdentifier else {
            return failed(.providerConfigurationMismatch)
        }
        guard configuration.filterSockets else {
            return failed(.socketFilteringDisabled)
        }
        guard !configuration.filterPackets,
              configuration.filterPacketProviderBundleIdentifier == nil else {
            return failed(.packetFilteringClaimed)
        }
        return .enabled
    }

    private func failed(_ failure: LifecycleHealthFailure) -> LifecycleState {
        .failed(message: failure.message)
    }

    private func finishPropertiesRequest(with state: LifecycleState) {
        machine = LifecycleStateMachine(state: state)
        activeRequest = nil
        activeRequestKind = nil
        switch state {
        case .awaitingApproval:
            retryAction = .status
        case .failed:
            retryAction = installedExtensionUpdateAvailable ? .activation : .status
        case .disabled:
            retryAction = .activation
        default:
            retryAction = nil
        }
        initialStatusResolved = true
        // A newer Rift updates its own filter once per launch. macOS doesn't ask
        // again when the update comes from the same team.
        if installedExtensionUpdateAvailable, !attemptedAutomaticUpdate {
            attemptedAutomaticUpdate = true
            installAndEnable()
        }
    }

    private func transition(_ event: LifecycleEvent) {
        do {
            let newState = try machine.apply(event)
            logger.notice("Lifecycle entered \(String(describing: newState), privacy: .public)")
        } catch {
            machine = LifecycleStateMachine(state: .failed(message: String(localized: "Something went wrong while updating the filter. Rift can’t confirm that connections are being filtered. Try again.")))
            retryAction = .status
            logger.error("Rejected lifecycle transition")
        }
    }
}

extension FilterLifecycleController: OSSystemExtensionRequestDelegate {
    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        let current = ExtensionIdentity(
            bundleIdentifier: existing.bundleIdentifier,
            shortVersion: existing.bundleShortVersion,
            buildVersion: existing.bundleVersion
        )
        let incoming = ExtensionIdentity(
            bundleIdentifier: ext.bundleIdentifier,
            shortVersion: ext.bundleShortVersion,
            buildVersion: ext.bundleVersion
        )
        guard permitsReplacement(existing: current, incoming: incoming) else {
            Task { @MainActor [weak self] in
                self?.retryAction = .activation
                self?.transition(.fail(
                    String(localized: "Rift didn’t replace the installed filter because this copy of Rift is older or doesn’t match. Use the latest version of Rift.")
                ))
            }
            return .cancel
        }
        Task { @MainActor [weak self] in
            self?.transition(.beginReplacement)
        }
        return .replace
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor [weak self] in
            self?.retryAction = .status
            self?.transition(.approvalRequired)
        }
    }

    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let kind = self.activeRequestKind
            if kind != .properties {
                self.activeRequest = nil
                self.activeRequestKind = nil
            }
            if result == .willCompleteAfterReboot {
                self.retryAction = nil
                switch kind {
                case .activation:
                    self.transition(.fail(
                        String(localized: "macOS will finish installing the filter after a restart. Restart your Mac, then open Rift again.")
                    ))
                case .deactivation:
                    self.transition(.fail(
                        String(localized: "macOS will finish removing the filter after a restart. Restart your Mac before you install Rift again.")
                    ))
                case .properties:
                    self.finishPropertiesRequest(with: .failed(
                        message: String(localized: "macOS can’t report the filter’s status until you restart your Mac.")
                    ))
                case nil:
                    break
                }
                return
            }
            switch kind {
            case .properties:
                break
            case .deactivation:
                self.retryAction = nil
                self.transition(.uninstallSucceeded)
            case .activation:
                self.retryAction = nil
                self.transition(.activationSucceeded)
                Task { await self.enableFilter() }
            case nil:
                break
            }
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let value = error as NSError
        Task { @MainActor [weak self] in
            guard let self else { return }
            let kind = self.activeRequestKind
            self.activeRequest = nil
            self.activeRequestKind = nil
            if value.domain == OSSystemExtensionErrorDomain,
               value.code == OSSystemExtensionError.missingEntitlement.rawValue {
                self.buildCanFilter = false
                self.initialStatusResolved = true
                self.retryAction = nil
                return
            }
            if kind == .properties {
                self.initialStatusResolved = true
                self.retryAction = .status
                self.machine = LifecycleStateMachine(
                    state: .failed(message: String(localized: "Rift couldn’t check the filter’s status with macOS. Try again. Error code: \(self.sanitized(error))."))
                )
                return
            }
            if value.domain == OSSystemExtensionErrorDomain,
               value.code == OSSystemExtensionError.authorizationRequired.rawValue {
                self.retryAction = .activation
                self.transition(.permissionDenied(String(localized: "macOS didn’t allow the filter. Approve Rift in System Settings, then try again.")))
            } else {
                self.retryAction = kind == .activation ? .activation : .status
                self.transition(.fail(String(localized: "The filter couldn’t be set up, so connections aren’t being filtered. Try again. Error code: \(value.domain) (\(String(value.code))).")))
            }
        }
    }

    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        foundProperties properties: [OSSystemExtensionProperties]
    ) {
        let observations = properties.map {
            InstalledExtensionObservation(
                identity: ExtensionIdentity(
                    bundleIdentifier: $0.bundleIdentifier,
                    shortVersion: $0.bundleShortVersion,
                    buildVersion: $0.bundleVersion
                ),
                enabled: $0.isEnabled,
                awaitingApproval: $0.isAwaitingUserApproval,
                uninstalling: $0.isUninstalling
            )
        }
        Task { @MainActor [weak self] in
            guard let self, self.activeRequestKind == .properties else { return }
            let state = await self.reconciledState(for: observations)
            self.finishPropertiesRequest(with: state)
        }
    }
}
