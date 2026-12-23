import AppKit
import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

enum ConnectionAlertFacts {
    /// Who vouches for the code, as the inspector names it.
    static func signerLabel(for identity: ProcessIdentity) -> String { ConnectionAlertDetailRows.signer(identity) }
}

/// Facts about the connection, and the two choices few people change. Nothing
/// here is needed to answer.
struct ConnectionAlertDetails: View {
    let prompt: PromptRequest
    @Bindable var answer: ConnectionAlertAnswer
    let controller: ControlPlaneController
    let labelWidth: CGFloat
    let typingNote: FocusState<Bool>.Binding
    @State private var rules: [(id: UUID, text: String)] = []

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: RiftDesign.Spacing.s, verticalSpacing: RiftDesign.Spacing.xs + 2) {
            ForEach(ConnectionAlertDetailRows.rows(for: prompt, country: country, signerName: answer.signerName)) { fact in
                row(Text("\(fact.title):")) { value(fact.value) }
            }
            if let note = ProcessNotes.shared.note(for: helperOrApp) {
                row(Text("About:")) { value(note) }
            }
            if let developer { row(Text("Developer:")) { value(developer) } }
            if !rules.isEmpty {
                row(Text(rules.count == 1 ? "Rule:" : "Rules:")) { value(rules.map(\.text).joined(separator: "\n")) }
            }
            if let profile = answer.activeProfile.profile {
                row(Text("Profile:")) {
                    Picker("Profile", selection: $answer.profileChoice) {
                        ForEach(AlertProfileChoice.allCases) { Text($0.menuTitle(current: profile.name)).tag($0) }
                    }
                    .labelsHidden()
                    .modifier(ConnectionAlertWidePopUp())
                    .disabled(makesNoRule)
                }
            }
            row(Text("Note:")) {
                VStack(alignment: .leading, spacing: RiftDesign.Spacing.xs) {
                    TextField("Note", text: $answer.note, prompt: Text("Saved with the rule"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1...3)
                        .focused(typingNote)
                        .disabled(makesNoRule)
                    if !answer.noteFits { Text("This note is too long.") }
                }
                // Room for the field's edge.
                .padding(.trailing, 1)
            }
            if let search {
                row(Text(verbatim: "")) {
                    Button("Search the Web") { NSWorkspace.shared.open(search) }
                        .buttonStyle(.link)
                        .help("Searches for this app and server in your browser")
                }
            }
        }
        .padding(.top, RiftDesign.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
#if DEBUG
            if controller.isUIFixture { return }
#endif
            NetworkMapStore.shared.load()
        }
        .task(id: prompt.affectingRuleIDs) { rules = await controller.ruleSummaries(prompt.affectingRuleIDs) }
    }

    private var makesNoRule: Bool { answer.isAnswered || answer.lifetime(for: prompt) == .once }

    private var helperOrApp: ProcessIdentity? { prompt.processIdentity ?? prompt.appIdentity }

    private var developer: String? {
        guard let explanation = answer.developerExplanation(for: prompt) else { return nil }
        guard explanation.describesConnection else {
            return String(localized: "Doesn’t mention this connection.")
        }
        return explanation.connections.flatMap { connection in
            [connection.purpose] + connection.services.map { "\($0.name): \($0.purpose)" }
        }
        .map { ConnectionAlertPresentation.developerText($0) }.joined(separator: "\n")
    }

    private var country: String? {
        guard prompt.direction == .outgoing, let address = prompt.endpoint?.address else { return nil }
        var code = NetworkMapStore.shared.countryCode(for: address)
#if DEBUG
        if controller.isUIFixture { code = MonitorFixtureData.countryCode(for: address) }
#endif
        return code.map { Locale.autoupdatingCurrent.localizedString(forRegionCode: $0) ?? $0 }
    }

    private var search: URL? {
        ConnectionWebSearch.url(
            identity: helperOrApp, fallbackName: MonitorQuery.identityLabel(prompt.application),
            host: ConnectionAlertPresentation.server(for: prompt)
        )
    }

    private func value(_ text: String) -> some View {
        Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: Text, @ViewBuilder content: () -> some View) -> some View {
        GridRow {
            title.foregroundStyle(.secondary).fixedSize()
                .frame(minWidth: labelWidth, alignment: .trailing)
                .gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
