import RiftControl
import RiftCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case alerts = "Alerts"
    case history = "History & Privacy"
    case policies = "Profiles & Blocklists"
    case networks = "Networks"
    case advanced = "Advanced"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .alerts: String(localized: "Alerts")
        case .history: String(localized: "History")
        case .policies: String(localized: "Profiles & Blocklists")
        case .networks: String(localized: "Networks")
        case .advanced: String(localized: "Advanced")
        }
    }
    var symbol: String {
        switch self {
        case .general: "gear"
        case .alerts: "bell"
        case .history: "clock"
        case .policies: "person.crop.rectangle.stack"
        case .networks: "wifi"
        case .advanced: "gearshape.2"
        }
    }
}

/// What a change in Settings did, when the control itself doesn't show it.
struct SettingsMessage: Equatable {
    let text: String
    var isProblem = true

    init(_ text: String, isProblem: Bool = true) {
        self.text = text
        self.isProblem = isProblem
    }

    /// Nothing for a change that took effect.
    init?(_ result: ConfigurationMutationResult) {
        guard result.requiresAttention else { return nil }
        self.init(result.message)
    }

    /// The lock's reason, when that's why a change was refused.
    @MainActor
    init(_ error: any Error, fallback: String) {
        self.init(ConfigurationLock.message(for: error) ?? ArchiveFileAccess.message(for: error, fallback: fallback))
    }
}

/// The profiles, groups and blocklists that several panes use.
struct SettingsDefinitions {
    var groups: [LocalRuleGroup] = []
    var profiles: [PolicyProfile] = []
    var blocklists: [BlocklistSource] = []
    var activeProfileID: UUID?
}

struct SettingsView: View {
    let controlPlane: ControlPlaneController
    let lifecycle: FilterLifecycleController?
    let isPreview: Bool
    @AppStorage("settingsSection") private var section: SettingsSection = .general
    @State private var definitions = SettingsDefinitions()
    @State private var message: SettingsMessage?

    var body: some View {
        TabView(selection: $section) {
            ForEach(SettingsSection.allCases) { item in
                VStack(spacing: 0) {
                    if isPreview {
                        RiftMessageBar(message: String(localized: "This is a preview. You can’t change settings.")) {}
                        Divider()
                    }
                    ConfigurationLockBanner()
                    pane(for: item)
                        .formStyle(.grouped)
                        .allowsHitTesting(!isPreview)
                        .accessibilityHidden(isPreview)
                        .disabled(ConfigurationLock.shared.isLocked)
                }
                .tabItem { Label(item.title, systemImage: item.symbol) }
                .tag(item)
            }
        }
        .frame(width: 640, height: 520)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message {
                VStack(spacing: 0) {
                    Divider()
                    RiftMessageBar(message: message.text, kind: message.isProblem ? .problem : .information) {
                        Button("Dismiss") { self.message = nil }
                    }
                }
            }
        }
        .riftAnnounces(message?.text)
        .onChange(of: section) { message = nil }
        .task {
#if DEBUG
            if isPreview, let pane = FixturePreviewOptions.settingsSection { section = pane }
#endif
            await loadDefinitions()
        }
    }

    @ViewBuilder
    private func pane(for section: SettingsSection) -> some View {
        switch section {
        case .general:
            GeneralSettingsPane(controlPlane: controlPlane, isPreview: isPreview, message: $message)
        case .alerts:
            AlertSettingsPane(controlPlane: controlPlane, message: $message)
        case .history:
            HistorySettingsPane(controlPlane: controlPlane, isPreview: isPreview, message: $message)
        case .policies:
            PolicySettingsPane(
                controlPlane: controlPlane, definitions: $definitions, message: $message, reload: loadDefinitions
            )
        case .networks:
            NetworkSettingsPane(profiles: definitions.profiles)
        case .advanced:
            AdvancedSettingsPane(
                controlPlane: controlPlane, lifecycle: lifecycle, isPreview: isPreview, message: $message
            )
        }
    }

    private func loadDefinitions() async {
#if DEBUG
        if isPreview {
            let configuration = MonitorFixtureData.ruleWorkspaceSnapshot.configuration
            definitions = SettingsDefinitions(
                groups: configuration.localGroups, profiles: configuration.profiles,
                blocklists: configuration.blocklists, activeProfileID: configuration.activeProfileID
            )
            return
        }
#endif
        do {
            let saved = try await controlPlane.policyDefinitions()
            definitions = SettingsDefinitions(
                groups: saved.groups, profiles: saved.profiles,
                blocklists: try await controlPlane.blocklistSources(), activeProfileID: saved.active
            )
        } catch {
            message = SettingsMessage(String(localized: "Couldn’t load profiles, groups, and blocklists."))
        }
    }
}
