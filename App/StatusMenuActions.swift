import AppKit
import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

extension AppSession {
    /// Does what a problem's button says, the same from the menu bar, the
    /// line above a page and Status.
    func perform(_ action: ProtectionStatus.Action) {
        switch action {
        case .setUp, .showStatus: destination = .health
        case .openSystemSettings: lifecycle?.openSystemSettings()
        case .turnOnFilter: lifecycle?.retrySetup()
        case .tryAgain:
            lifecycle?.refreshStatus()
            controlPlane.requestReconnect()
        case .resumeRules: resumeRules()
        case .reviewWaiting: showWaitingConnections()
        }
    }

    func showWaitingConnections() {
        PromptPanelController.shared.update(
            prompts: controlPlane.pendingPrompts, controller: controlPlane, artworkStore: applicationArtwork
        )
        PromptPanelController.shared.bringForward()
    }
}

/// Runs the commands of the menu bar menu.
@MainActor
final class StatusMenuActions {
    private let model: StatusMenuModel
    private var session: AppSession { model.session }
    private var controller: ControlPlaneController { session.controlPlane }
    private var results: ActionResultCenter { controller.actionResults }

    init(model: StatusMenuModel) { self.model = model }

    func run(_ command: StatusMenu.Command) {
        switch command {
        case .fix(let action): fix(action)
        case .setMode(let mode): setMode(mode)
        case .setProfile(let id): setProfile(id)
        case .reviewWaiting: session.showWaitingConnections()
        case .reviewApps: show(.review)
        case .allowForFiveMinutes(let id):
            if let row = model.rows[id] { allowForFiveMinutes(row) }
        case .showConnection(let id):
            controller.markRecentDenyViewed()
            session.requestedMonitorEventID = id
            show(.liveMap)
        case .showHistorySettings:
            UserDefaults.standard.set(SettingsSection.history.rawValue, forKey: "settingsSection")
            WindowActions.shared.showSettings()
        case .makeRulePermanent(let id):
            changeRule(String(localized: "The rule wasn’t changed. Try again.")) {
                try await self.controller.makeRulesPermanent([id], expectedGeneration: $0)
            }
        case .removeRule(let id):
            changeRule(String(localized: "The rule wasn’t removed. Try again.")) {
                try await self.controller.deleteRules([id], expectedGeneration: $0)
            }
        case .unlock: Task { await ConfigurationLock.shared.unlock(untilQuit: false) }
        case .openRift: WindowActions.shared.showMainWindow()
        case .openSettings: WindowActions.shared.showSettings()
        case .quit: quit()
        }
    }

    // MARK: Commands

    private func show(_ page: AppDestination) {
        session.destination = page
        WindowActions.shared.showMainWindow()
    }

    /// Status shows how a fix went, so it opens for the ones that take time.
    private func fix(_ action: ProtectionStatus.Action) {
        switch action {
        case .resumeRules: change { await self.session.setMode(PausedModeMemory.resumeMode)?.value }
        case .openSystemSettings, .reviewWaiting: session.perform(action)
        case .setUp, .showStatus, .turnOnFilter, .tryAgain:
            session.perform(action)
            show(.health)
        }
    }

    private func setMode(_ mode: OperationMode) {
        guard mode != model.mode else { return }
        if mode.needsConfirmation {
            guard confirm(mode.confirmationTitle, message: mode.confirmationMessage, button: mode.displayName) else { return }
        }
        change { await self.session.setMode(mode)?.value }
    }

    private func setProfile(_ id: UUID?) {
        guard !session.isUIFixture else { return }
        change {
            do {
                let result = try await self.controller.activateProfile(id)
                if result.requiresAttention { self.results.post(result.message, tone: .pending) }
            } catch {
                self.results.post(
                    ConfigurationLock.message(for: error) ?? String(localized: "Couldn’t switch profiles. Try again."),
                    tone: .failure
                )
            }
        }
    }

    private func changeRule(
        _ failure: String, _ operation: @escaping @MainActor (UInt64) async throws -> ConfigurationMutationResult
    ) {
        guard let generation = controller.desiredPolicyTuple?.generation else { return }
        change {
            do {
                let result = try await operation(generation)
                if result.requiresAttention { self.results.post(result.message, tone: .pending) }
            } catch {
                self.results.post(ConfigurationLock.message(for: error) ?? failure, tone: .failure)
            }
        }
    }

    /// Allows a blocked connection the way the Map does, with the narrowest
    /// useful scope.
    private func allowForFiveMinutes(_ row: MonitorEventRow, overridesBlocklist: Bool = false) {
        guard let breadth = MonitorRuleScope.options(for: [row]).first else { return }
        change {
            do {
                let change = try await self.controller.applyMonitorRule(
                    for: row, action: .allow, breadth: breadth, duration: .fiveMinutes,
                    elevatedOverrideConfirmed: overridesBlocklist
                )
                await self.report(change, row: row, breadth: breadth)
            } catch ControlPlaneController.RuleCommandError.elevatedOverrideRequiresConfirmation {
                guard self.confirm(
                    String(localized: "Allow a server on your blocklist?"),
                    message: String(localized: "This app can connect to \(RecentlyBlocked.server(row)) for 5 minutes. The server stays blocked for other apps."),
                    button: String(localized: "Allow for 5 Minutes")
                ) else { return }
                self.allowForFiveMinutes(row, overridesBlocklist: true)
            } catch ControlPlaneController.RuleCommandError.permanentRuleConflict(let rule) {
                self.results.post(String(localized: "A permanent rule blocks this server. Change that rule to allow it."), tone: .failure, ruleIDs: [rule])
            } catch ControlPlaneController.RuleCommandError.overriddenByRule(let rule) {
                self.results.post(
                    String(localized: "Nothing changed, because another rule still decides this connection."),
                    tone: .failure, ruleIDs: rule.map { [$0] } ?? []
                )
            } catch ControlPlaneController.RuleCommandError.incomingBlocklistOverride {
                self.results.post(String(localized: "This address is on a blocklist. To let it in, turn off its entry in Settings › Profiles & Blocklists."), tone: .failure)
            } catch {
                self.results.post(
                    ConfigurationLock.message(for: error) ?? String(localized: "The rule wasn’t added. Try again."), tone: .failure
                )
            }
        }
    }

    private func report(
        _ change: ControlPlaneController.MonitorRuleChange, row: MonitorEventRow, breadth: MonitorRuleBreadth
    ) async {
        guard let result = change.result else {
            results.post(String(localized: "This is already allowed."), ruleIDs: change.ruleIDs)
            return
        }
        // Another change can finish while the app's name is looked up.
        let saved = RuleChangeHistory.Saved(generation: controller.ruleChanges.finished, ruleIDs: change.ruleIDs)
        let flow = row.event.flow
        let sentence = RulePlainLanguage.change(
            action: .allow, application: DisplaySanitizer.plainText(await model.name(of: flow.sourceAppIdentity ?? flow.sourceProcessIdentity)),
            destination: MonitorRuleScope.phrase(
                breadth, host: RecentlyBlocked.server(row), domain: MonitorRuleScope.domain(for: row)?.ascii
            ),
            port: nil, incoming: flow.direction == .incoming, lasting: MonitorRuleDuration.fiveMinutes.phrase
        )
        results.post(
            result.requiresAttention ? "\(sentence) \(result.message)" : sentence,
            tone: result.requiresAttention ? .pending : .success, saved: saved
        )
    }

    private func quit() {
        let mode = model.mode ?? .degradedFallback
        if mode.quitNeedsConfirmation(waitingConnections: model.waitingConnections) {
            let blocksUnanswered = controller.filterSupportsExtendedPolicy
                && UserDefaults.standard.bool(forKey: UnansweredAlertSettings.blocksKey)
            guard confirm(
                String(localized: "Quit Rift?"), message: mode.quitMessage(blocksUnanswered: blocksUnanswered),
                button: String(localized: "Quit Rift")
            ) else { return }
        }
        NSApplication.shared.terminate(nil)
    }

    // MARK: Results

    /// Runs a change and makes sure its result is seen: in the main window's
    /// own line, or in an alert when that window isn't in view. A new mode or
    /// profile posts nothing, because its checkmark already shows it.
    private func change(reportsSuccess: Bool = true, _ operation: @escaping @MainActor () async -> Void) {
        let earlier = results.current?.id
        Task { @MainActor in
            await operation()
            guard let result = results.current, result.id != earlier, !WindowActions.shared.mainWindowIsInView else { return }
            results.dismiss()
            if reportsSuccess || result.tone != .success { alert(result) }
        }
    }

    private func alert(_ result: ActionResultCenter.Result) {
        let alert = NSAlert()
        alert.messageText = result.message
        alert.addButton(withTitle: String(localized: "OK"))
        if result.offersUndo, controller.canUndoRuleChange {
            alert.addButton(withTitle: String(localized: "Undo"))
            guard Self.show(alert) == .alertSecondButtonReturn else { return }
            change(reportsSuccess: false) { await self.session.undoRuleChange().value }
        } else if !result.ruleIDs.isEmpty {
            alert.addButton(withTitle: String(localized: "Show Rule"))
            guard Self.show(alert) == .alertSecondButtonReturn else { return }
            session.requestedRuleIDs = result.ruleIDs
            show(.rules)
        } else {
            _ = Self.show(alert)
        }
    }

    private func confirm(_ title: String, message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Cancel"))
        return Self.show(alert) == .alertFirstButtonReturn
    }

    /// Rift usually isn't the active app when its menu is used.
    private static func show(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal()
    }
}

/// SwiftUI's actions for opening Rift's windows, for the menu bar menu,
/// which is AppKit's.
@MainActor
final class WindowActions {
    static let shared = WindowActions()
    fileprivate var openWindow: OpenWindowAction?
    fileprivate var openSettings: OpenSettingsAction?

    /// False when it's closed, minimized, covered, or on another desktop.
    var mainWindowIsInView: Bool {
        NSApplication.shared.windows.contains {
            $0.identifier?.rawValue == "main" && $0.isVisible && $0.occlusionState.contains(.visible)
        }
    }

    func showMainWindow() {
        openWindow?(id: "main")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func showSettings() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        openSettings?()
    }
}

/// Adds no commands. The menu bar is built at launch even when no window
/// opens, so this is where the window actions are always available.
struct WindowActionCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        let _ = connect()
        CommandGroup(after: .appInfo) {}
    }

    private func connect() {
        WindowActions.shared.openWindow = openWindow
        WindowActions.shared.openSettings = openSettings
    }
}
