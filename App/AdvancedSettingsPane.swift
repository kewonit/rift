import RiftControl
import SwiftUI

/// Settings › Advanced.
struct AdvancedSettingsPane: View {
    let controlPlane: ControlPlaneController
    let lifecycle: FilterLifecycleController?
    let isPreview: Bool
    @Binding var message: SettingsMessage?
    /// A configuration file that was opened, with what it would change.
    @State private var pendingImport: PendingImport?
    @State private var restoreNeedsRetry = false
    @State private var diagnosticsOptions: DiagnosticsExportOptions = []
    @State private var diagnosticsPreview: DiagnosticsBundlePreview?
    @State private var showingResetConfirmation = false
    @State private var resetConfirmation = ""
    @State private var resettingConfiguration = false

    var body: some View {
        Form {
            configurationSection
            CLIAccessSection()
            diagnosticsSection
            if lifecycle != nil || isPreview {
                Section {
                    LabeledContent("Filter") {
                        UninstallFilterButton(controlPlane: controlPlane, lifecycle: lifecycle) {
                            message = SettingsMessage($0)
                        }
                    }
                }
            }
        }
        .task { await updateDiagnosticsPreview() }
        .alert("Replace your configuration?", isPresented: Binding(
            get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }
        ), presenting: pendingImport) { item in
            Button("Import", role: .destructive) { restoreConfiguration(item.data) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            // For a damaged configuration, the summary says that Rift keeps a
            // private copy of it. There's nothing readable to back up then.
            Text(item.replacesDamaged
                ? item.summary : item.summary + " " + String(localized: "Rift backs up your current configuration first."))
        }
        .alert("Reset the damaged configuration?", isPresented: $showingResetConfirmation) {
            TextField("Type RESET", text: $resetConfirmation)
            Button("Reset Configuration", role: .destructive, action: resetConfiguration)
                .disabled(resetConfirmation != "RESET")
            Button("Cancel", role: .cancel) { resetConfirmation = "" }
        } message: {
            Text("This deletes your rules, profiles, groups, and blocklists, and starts again in Allow and Watch. All connections are allowed until it finishes. Rift keeps a private copy of the damaged configuration. To continue, type RESET.")
        }
    }

    private var configurationSection: some View {
        Section {
            LabeledContent("Configuration") {
                Button("Export…", action: exportConfiguration)
                Button("Import…", action: importConfiguration)
            }
            if controlPlane.configurationRecoveryRequired {
                LabeledContent("Damaged configuration") {
                    Button("Reset…") {
                        resetConfirmation = ""
                        showingResetConfirmation = true
                    }
                    .disabled(resettingConfiguration || isPreview)
                }
            }
            if restoreNeedsRetry || controlPlane.canRollbackLastRestore {
                LabeledContent("Imported configuration") {
                    if restoreNeedsRetry { Button("Apply Again", action: retryRestore) }
                    Button("Undo Import", action: rollbackRestore)
                        .disabled(!controlPlane.canRollbackLastRestore)
                }
            }
        } footer: {
            Text("The file has your rules and settings, including the names of your networks and the addresses of your blocklists.")
        }
    }

    private var diagnosticsSection: some View {
        Section {
            LabeledContent("Diagnostics") {
                if lifecycle != nil || isPreview {
                    Button("Copy Summary") {
                        lifecycle?.copyRedactedDiagnostics()
                        message = SettingsMessage(String(localized: "Diagnostics summary copied."), isProblem: false)
                    }
                }
                Button("Save…", action: saveDiagnostics)
            }
            DisclosureGroup("Included in the file") {
                ForEach(diagnosticsPreview?.defaultSections ?? [], id: \.self) { Text($0).foregroundStyle(.secondary) }
                Toggle("Recent connections, with names masked", isOn: option(.recentActivity))
                Toggle("Rule summaries, with names masked", isOn: option(.ruleSummaries))
                Toggle("Recent Rift log entries", isOn: option(.appLogExcerpts))
            }
        } footer: {
            Text("Rift never sends diagnostics to anyone.")
        }
    }

    private func option(_ value: DiagnosticsExportOptions) -> Binding<Bool> {
        Binding(
            get: { diagnosticsOptions.contains(value) },
            set: { enabled in
                if enabled { diagnosticsOptions.insert(value) }
                else { diagnosticsOptions.remove(value) }
            }
        )
    }

    private func exportConfiguration() {
        perform(String(localized: "Couldn’t export the configuration.")) {
            let data = try await controlPlane.configurationArchiveData()
            try await ArchiveFileAccess.save(
                data: data, suggestedName: String(localized: "Rift Configuration.json")
            )
        }
    }

    private func importConfiguration() {
        Task { @MainActor in
            do {
                guard let data = try await ArchiveFileAccess.open() else { return }
                let summary = try await controlPlane.previewConfigurationArchive(data)
                let hasConfiguration = controlPlane.desiredPolicyTuple != nil
                pendingImport = PendingImport(
                    data: data, summary: summary,
                    replacesDamaged: controlPlane.configurationRecoveryRequired
                        || (controlPlane.configurationRecovery != nil && !hasConfiguration)
                )
            } catch ConfigurationArchiveError.ruleSubset {
                message = SettingsMessage(String(localized: "This file has some rules, not a whole configuration. To add them, use Import Rules on the Rules page."))
            } catch {
                message = SettingsMessage(error, fallback: String(localized: "Rift couldn’t read this file. Choose a configuration file exported from Rift."))
            }
        }
    }

    private func restoreConfiguration(_ data: Data) {
        Task { @MainActor in
            do {
                switch try await controlPlane.restoreConfigurationArchive(data) {
                case .enforced:
                    restoreNeedsRetry = false
                    message = SettingsMessage(String(localized: "The imported configuration is in effect."), isProblem: false)
                case .savedPendingEnforcement:
                    restoreNeedsRetry = true
                    message = Self.notInEffect
                }
            } catch {
                message = SettingsMessage(ConfigurationLock.message(for: error) ?? Self.failureMessage(error))
            }
        }
    }

    private static var notInEffect: SettingsMessage {
        SettingsMessage(String(localized: "The imported configuration is saved, but the filter isn’t using it yet."))
    }

    private static func failureMessage(_ error: any Error) -> String {
        switch error as? ConfigurationDatabaseError {
        case .unsupportedSchema:
            String(localized: "A newer version of Rift saved this configuration, so nothing changed. Update Rift, then try again.")
        case .recoveryRollbackFailed:
            String(localized: "The import didn’t finish, and Rift couldn’t put the original configuration back. A private copy is in the Configuration Quarantine folder. Check it before you try again.")
        case .recoveryPreparationCleanupFailed, .schemaPreflightCleanupFailed:
            String(localized: "Nothing was imported, and your configuration hasn’t changed. Rift couldn’t remove a temporary file.")
        case .invalidDatabaseDirectory, .integrityCheckFailed, nil:
            String(localized: "Nothing was imported. Your configuration hasn’t changed.")
        }
    }

    private func saveDiagnostics() {
        perform(String(localized: "Couldn’t save diagnostics.")) {
            let data = try await controlPlane.diagnosticsBundleData(options: diagnosticsOptions)
            try await ArchiveFileAccess.save(
                data: data, suggestedName: String(localized: "Rift Diagnostics.json")
            )
        }
    }

    private func retryRestore() {
        Task { @MainActor in
            let outcome = try? await controlPlane.retryPendingConfiguration()
            restoreNeedsRetry = outcome != .enforced
            message = outcome == .enforced
                ? SettingsMessage(String(localized: "The imported configuration is in effect."), isProblem: false) : Self.notInEffect
        }
    }

    private func rollbackRestore() {
        Task { @MainActor in
            do {
                let outcome = try await controlPlane.rollbackLastRestore()
                restoreNeedsRetry = outcome == .savedPendingEnforcement
                message = outcome == .enforced
                    ? SettingsMessage(String(localized: "Your previous configuration is back in effect."), isProblem: false)
                    : SettingsMessage(String(localized: "Your previous configuration is back, but the filter isn’t using it yet."))
            } catch {
                message = SettingsMessage(error, fallback: String(localized: "Couldn’t undo the import. Your configuration hasn’t changed."))
            }
        }
    }

    private func resetConfiguration() {
        guard !isPreview, resetConfirmation == "RESET" else { return }
        resettingConfiguration = true
        resetConfirmation = ""
        Task {
            do {
                let outcome = try await controlPlane.resetConfiguration()
                message = outcome == .enforced
                    ? SettingsMessage(String(localized: "The configuration was reset. Rift is in Allow and Watch."), isProblem: false)
                    : SettingsMessage(String(localized: "The configuration was reset. All connections are allowed until the filter reconnects."))
            } catch {
                message = SettingsMessage(String(localized: "The configuration wasn’t reset, and all connections may be allowed for now. Sign in to the Mac account that manages Rift, then try again."))
            }
            resettingConfiguration = false
        }
    }

    private func updateDiagnosticsPreview() async {
        diagnosticsPreview = try? await controlPlane.diagnosticsPreview(
            options: diagnosticsOptions
        )
    }

    private func perform(
        _ failureMessage: String,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        Task { @MainActor in
            do { try await operation() }
            catch { message = SettingsMessage(error, fallback: failureMessage) }
        }
    }
}

private struct PendingImport {
    let data: Data
    let summary: String
    let replacesDamaged: Bool
}

/// Removes the filter. Rift first makes sure no connection stays blocked
/// without it.
private struct UninstallFilterButton: View {
    let controlPlane: ControlPlaneController
    let lifecycle: FilterLifecycleController?
    let report: (String) -> Void
    @State private var isConfirming = false
    @State private var isPreparing = false

    var body: some View {
        Button("Uninstall…") { isConfirming = true }
            .disabled(isPreparing || lifecycle?.operationInProgress == true)
            .alert("Uninstall the filter?", isPresented: $isConfirming) {
                Button("Uninstall", role: .destructive, action: uninstall)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All connections will be allowed. Your rules stay on this Mac.")
            }
    }

    private func uninstall() {
        guard let lifecycle else { return }
        isPreparing = true
        Task { @MainActor in
            let prepared = await controlPlane.prepareForUninstall()
            isPreparing = false
            guard prepared else {
                report(String(localized: "The filter wasn’t removed, because Rift couldn’t confirm that all connections would be allowed. Try again."))
                return
            }
            lifecycle.uninstall()
        }
    }
}
