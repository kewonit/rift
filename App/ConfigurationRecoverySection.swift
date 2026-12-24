import RiftControl
import SwiftUI

/// The way back when Rift can't read its rules: restore a backup, import a
/// file, or start fresh.
struct ConfigurationRecoverySection: View {
    @Bindable var session: AppSession
    @Environment(\.openSettings) private var openSettings
    @State private var backupDay: String?
    @State private var checked = false
    @State private var restoring = false
    @State private var showingConfirmation = false

    private var controller: ControlPlaneController { session.controlPlane }

    var body: some View {
        Section {
            LabeledContent("Latest backup") {
                if let backupDay {
                    Text(backupDay)
                    Button("Restore…") { showingConfirmation = true }.disabled(restoring)
                } else {
                    Text(checked ? "None that Rift can read" : "Checking…")
                }
            }
            LabeledContent("Other ways to recover") {
                Button("Import or Reset…", action: openAdvancedSettings)
            }
        } footer: {
            Text("Rift keeps a private copy of the damaged configuration.")
        }
        .task {
            backupDay = await controller.latestBackupDay()
            checked = true
        }
        .alert("Restore the backup from \(backupDay ?? "")?", isPresented: $showingConfirmation) {
            Button("Restore", action: restore)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changes you made after this backup won’t come back.")
        }
    }

    private func openAdvancedSettings() {
        UserDefaults.standard.set(SettingsSection.advanced.rawValue, forKey: "settingsSection")
        openSettings()
    }

    private func restore() {
        restoring = true
        Task { @MainActor in
            defer { restoring = false }
            do {
                _ = try await controller.restoreLatestBackup()
                controller.actionResults.post(String(localized: "The backup was restored."))
            } catch {
                controller.actionResults.post(
                    String(localized: "Rift couldn’t restore the backup. Try importing a file."),
                    tone: .failure
                )
            }
        }
    }
}
