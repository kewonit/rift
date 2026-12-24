import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// Settings › General.
struct GeneralSettingsPane: View {
    let controlPlane: ControlPlaneController
    let isPreview: Bool
    @Binding var message: SettingsMessage?
    @State private var baseMode: OperationMode = .silentAllow
    @State private var effectiveMode: OperationMode = .silentAllow
    @State private var activeProfileName: String?
    @State private var pendingMode: OperationMode?
    @State private var isLoaded = false
    @State private var isSaving = false
    @State private var opensAtLogin = LoginItem.isEnabled

    private var isReady: Bool { isPreview || controlPlane.desiredPolicyTuple != nil }

    var body: some View {
        Form {
            Section {
                Picker(selection: Binding(get: { baseMode }, set: choose)) {
                    ForEach(OperationMode.choices, id: \.self) { Text($0.displayName).tag($0) }
                } label: {
                    Text("Default mode")
                    Text(isReady ? baseMode.summary : String(localized: "You can choose a mode after you install the filter."))
                }
                .disabled(isSaving || !isLoaded || !isReady)
                if effectiveMode != baseMode {
                    LabeledContent("Current mode", value: currentModeLabel)
                }
            }
            Section {
                Toggle("Open Rift at login", isOn: Binding(get: { opensAtLogin }, set: setLoginItem))
                GlobalShortcutToggle()
            }
            Section {
                LabeledContent("Rules and settings") {
                    Button("Lock Configuration") { ConfigurationLock.shared.lock() }
                }
            } footer: {
                Text("While locked, you need Touch ID or your login password to make changes. You can still answer alerts with Only This Time, and automatic changes continue.")
            }
            if let updater = RiftUpdater.shared {
                UpdateSettingsSection(updater: updater)
            }
        }
        .modifier(ModeChangeConfirmation(pendingMode: $pendingMode, confirm: save))
        .task {
            opensAtLogin = LoginItem.isEnabled
            await load()
        }
    }

    private var currentModeLabel: String {
        activeProfileName.map { String(localized: "\(effectiveMode.displayName), from the \($0) profile") }
            ?? effectiveMode.displayName
    }

    @discardableResult
    private func load() async -> Bool {
#if DEBUG
        if isPreview {
            let configuration = MonitorFixtureData.ruleWorkspaceSnapshot.configuration
            baseMode = configuration.baseOperationMode
            effectiveMode = configuration.operationMode
            activeProfileName = configuration.profiles.first { $0.id == configuration.activeProfileID }?.name
            isLoaded = true
            return true
        }
#endif
        guard let saved = try? await controlPlane.policyPresentation() else { return false }
        baseMode = saved.baseMode
        effectiveMode = saved.effectiveMode
        activeProfileName = saved.profile?.name
        isLoaded = true
        return true
    }

    private func choose(_ mode: OperationMode) {
        guard mode != baseMode else { return }
        if mode.needsConfirmation { pendingMode = mode } else { save(mode) }
    }

    private func save(_ mode: OperationMode) {
        if mode == .filterOff { PausedModeMemory.remember(baseMode) }
        let previous = baseMode
        baseMode = mode
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                message = SettingsMessage(try await controlPlane.setBaseMode(mode))
            } catch {
                baseMode = previous
                message = SettingsMessage(error, fallback: String(localized: "Couldn’t change the default mode. Try again."))
            }
            await load()
        }
    }

    private func setLoginItem(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            message = SettingsMessage(LoginItem.failureMessage)
        }
        opensAtLogin = LoginItem.isEnabled
    }
}

/// Settings › Alerts.
struct AlertSettingsPane: View {
    let controlPlane: ControlPlaneController
    @Binding var message: SettingsMessage?
    @AppStorage("notificationsEnabled") private var notificationsEnabled = false
    @AppStorage("notificationSensitiveDetails") private var showsServers = false
    @AppStorage(NotificationKinds.blocked.rawValue) private var notifyBlocked = true
    @AppStorage(NotificationKinds.undecided.rawValue) private var notifyUndecided = true
    @AppStorage(NotificationKinds.ruleMatches.rawValue) private var notifyRuleMatches = true
    @AppStorage(NotificationKinds.ruleSound.rawValue) private var notifyRuleSound = false
    @AppStorage(AlertDefaults.lifetimeKey) private var lifetime = AlertDefaults.lastUsed
    @AppStorage(AlertDefaults.scopeKey) private var scope = "Current profile"
    @AppStorage(AlertDefaults.destinationKey) private var destination = AlertDefaults.lastUsed
    @AppStorage(PromptPanelController.keepMinimizedKey) private var keepAlertsMinimized = false
    @AppStorage(ConnectionAlertCountdown.blocksUnansweredKey) private var blocksUnanswered = false
    @AppStorage(UnansweredAlertSettings.waitSecondsKey) private var waitSeconds = UnansweredAlertSettings.defaultWaitSeconds
    @AppStorage(StatusMenuModel.recentlyBlockedKey) private var recentlyBlockedLimit = 5

    /// The filter holds the wait and blocks unanswered connections itself.
    private var filterEnforcesUnanswered: Bool { controlPlane.filterSupportsExtendedPolicy }

    var body: some View {
        Form {
            Section {
                Toggle("Show notifications", isOn: $notificationsEnabled)
                    .onChange(of: notificationsEnabled) { _, value in updateNotifications(asks: value) }
                Group {
                    Toggle("Blocked connections", isOn: $notifyBlocked)
                    Toggle("Connections with no rule", isOn: $notifyUndecided)
                    Toggle("Connections that match a Notify rule", isOn: $notifyRuleMatches)
                    Toggle("Play a sound for Notify rules", isOn: $notifyRuleSound)
                        .disabled(!notifyRuleMatches)
                        .onChange(of: notifyRuleSound) { _, value in if value { updateNotifications(asks: true) } }
                    Toggle("Show server names", isOn: $showsServers)
                }
                .disabled(!notificationsEnabled)
            } header: {
                Text("Notifications")
            } footer: {
                Text("Server names can appear on the Lock Screen.")
            }
            Section {
                Picker("Remember decisions", selection: $lifetime) {
                    Text("As Last Time").tag(AlertDefaults.lastUsed)
                    Divider()
                    ForEach(AlertLifetime.allCases) { Text($0.menuTitle).tag($0.rawValue) }
                }
                Picker("New rules cover", selection: $destination) {
                    Text("As Last Time").tag(AlertDefaults.lastUsed)
                    Divider()
                    Text("This Server").tag(AlertDestinationChoice.exact.rawValue)
                    Text("This Server, Any Port").tag(AlertDestinationChoice.anyPort.rawValue)
                    Text("This Domain and Subdomains").tag(AlertDestinationChoice.domain.rawValue)
                }
                Picker("Add new rules to", selection: $scope) {
                    Text("Active Profile").tag("Current profile")
                    Text("All Profiles").tag("All profiles")
                }
                Toggle("Show alerts minimized", isOn: $keepAlertsMinimized)
            } header: {
                Text("Alerts")
            } footer: {
                Text("Alerts with a warning, such as for an unsigned app, always start with Only This Time and This Server, and Return blocks.")
            }
            Section {
                Picker("If you don’t answer", selection: $blocksUnanswered) {
                    Text("Allow the Connection").tag(false)
                    Text("Block the Connection").tag(true)
                }
                .onChange(of: blocksUnanswered) { controlPlane.syncUnansweredAlerts() }
                Picker("Wait for an answer", selection: $waitSeconds) {
                    ForEach(UnansweredAlertSettings.waitChoices, id: \.self) { seconds in
                        Text(UnansweredAlertSettings.waitTitle(seconds)).tag(seconds)
                    }
                }
                .disabled(!filterEnforcesUnanswered)
                .onChange(of: waitSeconds) { controlPlane.syncUnansweredAlerts() }
            } footer: {
                Text(unansweredFooter)
            }
            Section("Menu Bar") {
                Picker("Recently blocked connections", selection: $recentlyBlockedLimit) {
                    Text("None").tag(0)
                    ForEach(1...RecentlyBlocked.maximum, id: \.self) { Text($0.formatted()).tag($0) }
                }
            }
        }
        .onAppear(perform: normalizeStoredValues)
    }

    private var unansweredFooter: String {
        let settings = UnansweredAlertSettings(blocks: blocksUnanswered, storedWaitSeconds: waitSeconds)
        return [
            filterEnforcesUnanswered
                ? String(localized: "UDP connections wait 8 seconds at most.")
                : String(localized: "You can change the wait when the filter is on and up to date."),
            settings.explanation(filterEnforces: filterEnforcesUnanswered),
        ].compactMap { $0 }.joined(separator: " ")
    }

    /// Older versions saved values these pickers no longer offer.
    private func normalizeStoredValues() {
        recentlyBlockedLimit = min(max(recentlyBlockedLimit, 0), RecentlyBlocked.maximum)
        lifetime = AlertDefaults.normalizedLifetimePreset(lifetime)
        destination = AlertDefaults.normalizedDestinationPreset(destination)
        if !["Current profile", "All profiles"].contains(scope) { scope = "Current profile" }
    }

    private func updateNotifications(asks: Bool) {
        controlPlane.requestActivitySubscriptionUpdate()
        guard asks else { return }
        Task { @MainActor in
            do {
                if try await !controlPlane.requestNotificationPermission() {
                    notificationsEnabled = false
                    message = SettingsMessage(String(localized: "macOS doesn’t allow notifications from Rift. Turn them on in System Settings › Notifications."))
                }
            } catch {
                notificationsEnabled = false
                message = SettingsMessage(String(localized: "Rift couldn’t ask for permission to show notifications. Try again."))
            }
            controlPlane.requestActivitySubscriptionUpdate()
        }
    }
}
