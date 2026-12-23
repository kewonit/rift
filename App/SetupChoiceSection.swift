import RiftControl
import RiftCore
import SwiftUI

/// The last step of setup: how Rift should behave, and the choices that
/// decide what the first week is like. Allow and Watch keeps a week of
/// history, so there is something to review; Ask Me starts with Apple's own
/// services allowed, so there are fewer questions.
struct SetupChoiceSection: View {
    /// How long setup keeps history. Settings › History allows 1 to 365 days.
    static let historyDays = 7

    @Bindable var session: AppSession
    let finish: () -> Void
    @State private var choice: OperationMode = .silentAllow
    @State private var opensAtLogin = LoginItem.isEnabled
    @State private var keepsHistory = true
    @State private var allowsAppleServices = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        Section {
            Picker("How should Rift handle new connections?", selection: $choice) {
                option(.silentAllow, String(localized: "New connections are allowed. You can block any of them later."))
                option(.alert, String(localized: "Rift asks you about each new connection. Expect many questions at first."))
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        } header: {
            Text("How should Rift handle new connections?")
        }
        Section {
            Toggle("Open Rift at login", isOn: $opensAtLogin)
            Toggle("Keep \(Self.historyDays) days of connection history", isOn: $keepsHistory)
            Toggle("Allow Apple system services", isOn: $allowsAppleServices)
        } footer: {
            HStack {
                if let failure {
                    Label {
                        Text(failure)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                    }
                }
                Spacer()
                Button("Continue", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving)
            }
        }
        .onChange(of: choice) { _, value in
            if value == .alert { opensAtLogin = true }
            keepsHistory = value == .silentAllow
            allowsAppleServices = value == .alert
        }
    }

    private func option(_ mode: OperationMode, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.xxs) {
            Text(mode.displayName)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, RiftDesign.Spacing.xxs)
        .tag(mode)
    }

    private func save() {
        guard !session.isUIFixture else {
            finish()
            return
        }
        saving = true
        failure = nil
        let controller = session.controlPlane
        let choice = choice
        let allowsAppleServices = allowsAppleServices
        Task { @MainActor in
            defer { saving = false }
            do {
                // The group goes in first, so Ask Me doesn't ask about Apple's services.
                if allowsAppleServices {
                    let groups = try await controller.policyDefinitions().groups
                    if !groups.contains(where: { $0.name == BuiltInRuleGroups.macOSServicesName }) {
                        try await controller.addMacOSServicesGroup()
                    }
                }
                if choice != .silentAllow { _ = try await controller.setEffectiveMode(choice) }
                if keepsHistory {
                    try await controller.configureHistory(
                        enabled: true, retentionDays: Self.historyDays, maximumFlows: 50_000
                    )
                }
            } catch {
                failure = String(localized: "Your choice wasn’t saved. Try again.")
                return
            }
            finish()
            do {
                try LoginItem.set(opensAtLogin)
            } catch {
                controller.actionResults.post(LoginItem.failureMessage, tone: .pending)
            }
        }
    }
}

extension LoginItem {
    static let failureMessage = String(
        localized: "macOS couldn’t change whether Rift opens at login. Check Login Items in System Settings."
    )
}
