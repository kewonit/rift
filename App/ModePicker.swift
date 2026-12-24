import RiftControl
import RiftCore
import SwiftUI

/// The mode, as a pop-up button in the toolbar of every page.
struct ModePicker: View {
    @Bindable var session: AppSession
    @State private var pendingMode: OperationMode?

    private var controller: ControlPlaneController { session.controlPlane }

    private var canChange: Bool {
        session.isUIFixture || controller.desiredPolicyTuple != nil && !ConfigurationLock.shared.isLocked
    }

    /// The mode in effect, or the saved one while the filter can't confirm it.
    private var mode: OperationMode {
        if case .active(let mode) = session.protectionStatus.state { return mode }
        return controller.currentMode
    }

    var body: some View {
        Picker("Mode", selection: Binding(get: { mode }, set: request)) {
            ForEach(OperationMode.choices, id: \.self) { mode in
                Text(mode.displayName).tag(mode)
            }
            // A mode Rift can't confirm still needs a name in the button.
            if !OperationMode.choices.contains(mode) {
                Text(mode.displayName).tag(mode)
            }
        }
        .pickerStyle(.menu)
        .disabled(!canChange)
        .help(mode.summary)
        .modifier(ModeChangeConfirmation(pendingMode: $pendingMode, confirm: set))
    }

    private func request(_ choice: OperationMode) {
        guard choice != mode else { return }
        if choice.needsConfirmation { pendingMode = choice } else { set(choice) }
    }

    private func set(_ mode: OperationMode) { session.setMode(mode) }
}
