import RiftControl
import SwiftUI

/// Settings › History. Changes apply as they're made.
struct HistorySettingsPane: View {
    private struct Values: Equatable {
        var isEnabled = false
        var days = HistoryLimits.defaultRetentionDays
        var flows = HistoryLimits.defaultMaximumFlows
    }

    let controlPlane: ControlPlaneController
    let isPreview: Bool
    @Binding var message: SettingsMessage?
    @State private var values = Values()
    /// What Rift last saved. Nil until it's loaded, so nothing is saved
    /// before then.
    @State private var saved: Values?
    @State private var saveTask: Task<Void, Never>?
    @State private var hostnameCoverage: HistoryHostnameCoverage?
    @State private var pendingExport: HistoryExportFormat?
    @State private var isTurningOff = false
    @State private var isClearing = false

    var body: some View {
        Form {
            Section {
                Toggle("Save connection history", isOn: $values.isEnabled)
                Group {
                    Picker("Keep for", selection: $values.days) {
                        ForEach(HistoryLimits.dayChoices(including: values.days), id: \.self) {
                            Text(HistoryLimits.daysLabel($0)).tag($0)
                        }
                    }
                    Picker("Keep up to", selection: $values.flows) {
                        ForEach(HistoryLimits.flowChoices(including: values.flows), id: \.self) {
                            Text("\($0.formatted()) connections").tag($0)
                        }
                    }
                }
                .disabled(!values.isEnabled)
            } footer: {
                Text(footer)
            }
            if values.isEnabled, let coverage = hostnameCoverage, let share = coverage.shareWithoutHostname {
                Section {
                    LabeledContent("Connections without a server name") {
                        Text("\(coverage.withoutHostname.formatted()) of \(coverage.outgoing.formatted()) (\(share.formatted(.percent.precision(.fractionLength(0...1)))))")
                            .monospacedDigit()
                    }
                } footer: {
                    Text("Over the last 7 days. Rules and blocklists that use names can’t match these connections.")
                }
            }
            Section {
                LabeledContent("Saved connections") {
                    Menu("Export") {
                        Button("CSV…") { pendingExport = .csv }
                        Button("JSON…") { pendingExport = .json }
                    }
                    .fixedSize()
                    Button("Clear…") { isClearing = true }
                }
            }
        }
        .task { await load() }
        .task(id: values.isEnabled) { await loadCoverage() }
        .onChange(of: values) { valuesChanged() }
        .modifier(HistoryAlerts(
            pendingExport: $pendingExport, isTurningOff: $isTurningOff, isClearing: $isClearing,
            export: export,
            turnOff: { save(clearsHistory: $0, clearsUsage: $1) },
            keepOn: { values.isEnabled = true },
            clear: clear
        ))
    }

    private var footer: String {
        guard values.isEnabled else {
            return String(localized: "While history is off, Rift keeps recent connections for up to five minutes, and only while the Map or menu is open. Your rules still apply.")
        }
        let limits = String(localized: "Rift deletes the oldest connections when it reaches either limit.")
        guard values.flows > HistoryLimits.maximumLoadedFlows else { return limits }
        let shown = String(localized: "The Map and Review show the newest \(HistoryLimits.maximumLoadedFlows.formatted()).")
        return "\(limits) \(shown)"
    }

    private func load() async {
#if DEBUG
        if isPreview {
            values.isEnabled = true
            return
        }
#endif
        guard saveTask == nil else { return }
        do {
            guard let settings = try await controlPlane.historySettings() else { return }
            let loaded = Values(isEnabled: settings.enabled, days: settings.retentionDays, flows: settings.maximumFlows)
            saved = loaded
            values = loaded
        } catch {
            message = SettingsMessage(String(localized: "Couldn’t load the history settings. Try again."))
        }
    }

    private func loadCoverage() async {
        guard values.isEnabled else {
            hostnameCoverage = nil
            return
        }
        hostnameCoverage = try? await controlPlane.history?.hostnameCoverage(since: Date().addingTimeInterval(-7 * 86_400))
    }

    /// Waits a moment, so going through a menu with the keyboard saves once.
    /// Turning history off first asks what to do with it.
    private func valuesChanged() {
        guard let saved, !isPreview, values != saved else { return }
        saveTask?.cancel()
        saveTask = nil
        if saved.isEnabled, !values.isEnabled {
            isTurningOff = true
            return
        }
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            save(clearsHistory: false, clearsUsage: false)
            saveTask = nil
        }
    }

    private func save(clearsHistory: Bool, clearsUsage: Bool) {
        let values = values
        saved = values
        perform(String(localized: "Couldn’t change the history settings. Try again.")) {
            try await controlPlane.configureHistory(
                enabled: values.isEnabled, retentionDays: values.days, maximumFlows: values.flows
            )
            if clearsHistory { try await controlPlane.clearHistory(clearUsage: clearsUsage) }
        }
    }

    private func clear(usage: Bool) {
        perform(usage
            ? String(localized: "Couldn’t clear the history and rule usage. Try again.")
            : String(localized: "Couldn’t clear the history. Try again.")) {
            try await controlPlane.clearHistory(clearUsage: usage)
        }
    }

    private func export() {
        guard let format = pendingExport else { return }
        pendingExport = nil
        perform(String(localized: "Couldn’t export the history. If it’s too long for JSON, try CSV.")) {
            let data = try await controlPlane.historyExportData(format: format)
            try await ArchiveFileAccess.save(
                data: data,
                suggestedName: String(localized: "Rift Connection History.\(format == .json ? "json" : "csv")")
            )
        }
    }

    private func perform(_ failure: String, _ operation: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await operation()
                message = nil
            } catch {
                message = SettingsMessage(error, fallback: failure)
                await load()
            }
        }
    }
}

/// The questions Settings › History asks first.
private struct HistoryAlerts: ViewModifier {
    @Binding var pendingExport: HistoryExportFormat?
    @Binding var isTurningOff: Bool
    @Binding var isClearing: Bool
    let export: () -> Void
    let turnOff: (_ clearsHistory: Bool, _ clearsUsage: Bool) -> Void
    let keepOn: () -> Void
    let clear: (_ usage: Bool) -> Void

    func body(content: Content) -> some View {
        content
            .alert("Export the connection history?", isPresented: Binding(
                get: { pendingExport != nil }, set: { if !$0 { pendingExport = nil } }
            )) {
                Button("Export…", action: export)
                Button("Cancel", role: .cancel) { pendingExport = nil }
            } message: {
                Text("The file shows which apps connected to which servers, and when.")
            }
            .alert("Turn off connection history?", isPresented: $isTurningOff) {
                Button("Keep Saved History") { turnOff(false, false) }
                Button("Clear History", role: .destructive) { turnOff(true, false) }
                Button("Clear History and Rule Usage", role: .destructive) { turnOff(true, true) }
                Button("Cancel", role: .cancel, action: keepOn)
            } message: {
                Text("Rift stops saving new connections. You can keep or clear what it already saved.")
            }
            .alert("Clear the connection history?", isPresented: $isClearing) {
                Button("Clear History", role: .destructive) { clear(false) }
                Button("Clear History and Rule Usage", role: .destructive) { clear(true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You can’t undo this. Your rules and settings don’t change.")
            }
    }
}
