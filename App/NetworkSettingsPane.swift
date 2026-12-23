import AppKit
import CoreLocation
import RiftControl
import RiftCore
import SwiftUI

/// Settings › Networks: which profile to use on which network.
struct NetworkSettingsPane: View {
    let profiles: [PolicyProfile]
    @Bindable private var switcher = NetworkProfileSwitcher.shared

    var body: some View {
        Form {
            Section {
                Toggle("Switch profiles by network", isOn: $switcher.enabled)
                Toggle("Notify me about switches and new networks", isOn: $switcher.notifies)
                    .disabled(!switcher.enabled)
                Toggle("Recognize Wi-Fi networks by name", isOn: $switcher.usesWiFiNames)
                if switcher.usesWiFiNames { locationProblem }
            } footer: {
                Text(footer)
            }
            Section("This Network") {
                if let current = switcher.current, let key = current.key {
                    picker(current.displayName, key: key, choice: switcher.remembered[key]?.choice ?? switcher.otherNetworks)
                    if let network = switcher.remembered[key], network.choice != .leaveAsIs {
                        Toggle("Switch even when it’s less strict", isOn: Binding(
                            get: { network.allowsLessStrictSwitch == true },
                            set: { switcher.setAllowsLessStrict($0, for: key) }
                        ))
                    }
                } else {
                    Text("Not connected to a network Rift can recognize.").foregroundStyle(.secondary)
                }
                if let message = switcher.lastMessage {
                    Text(message).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("New networks", selection: $switcher.otherNetworks) { choices }
                let others = switcher.remembered.values
                    .filter { $0.key != switcher.current?.key }
                    .sorted { $0.lastSeenAt > $1.lastSeenAt }
                ForEach(others) { network in
                    HStack {
                        picker(Self.name(of: network), key: network.key, choice: network.choice)
                        Button {
                            switcher.forget(network.key)
                        } label: {
                            Label("Forget \(DisplaySanitizer.plainText(Self.name(of: network)))", systemImage: "minus.circle")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .help("Forget this network")
                    }
                }
            } header: {
                Text("Other Networks")
            }
        }
    }

    private var footer: String {
        let strictness = String(localized: "Rift switches on its own only to a profile that’s at least as strict. For a less strict one it notifies you, because any network can copy the name of yours.")
        guard switcher.usesWiFiNames else { return strictness }
        return strictness + " " + String(localized: "Reading Wi-Fi names needs Location Services. Rift doesn’t read your location.")
    }

    @ViewBuilder
    private var locationProblem: some View {
        switch switcher.locationStatus {
        case .denied, .restricted:
            LabeledContent {
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } label: {
                HStack(spacing: RiftDesign.Spacing.s) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .accessibilityHidden(true)
                    Text("Location Services is off for Rift")
                }
            }
        default: EmptyView()
        }
    }

    private func picker(_ title: String, key: String, choice: NetworkProfileChoice) -> some View {
        Picker(DisplaySanitizer.plainText(title), selection: Binding(
            get: { choice },
            set: { switcher.setChoice($0, for: key) }
        )) { choices }
    }

    @ViewBuilder
    private var choices: some View {
        Text("Leave the profile as it is").tag(NetworkProfileChoice.leaveAsIs)
        Text("No profile").tag(NetworkProfileChoice.noProfile)
        if !profiles.isEmpty { Divider() }
        ForEach(profiles) { profile in
            Text(profile.name).tag(NetworkProfileChoice.profile(profile.id))
        }
    }

    /// A remembered network's name in the current language. Its saved name
    /// stays in English, so it's worked out again from its key.
    private static func name(of network: RememberedNetwork) -> String {
        NetworkIdentity.displayName(forKey: network.key) ?? network.name
    }
}
