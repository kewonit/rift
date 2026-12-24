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
                    if !answer.noteFits(prompt) { Text("This note is too long.") }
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

/// The parts above the buttons, one below the other. When they don't fit in the
/// room, Details and the developer's text take less of it and scroll.
struct ConnectionAlertColumn: Layout {
    enum Part: LayoutValueKey {
        case fixed, details, developerText
        static let defaultValue = Part.fixed
    }

    /// Nil to give everything the height it needs.
    let room: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? ConnectionAlertView.textWidth
        return CGSize(width: width, height: heights(subviews, width: width).reduce(0, +) + gaps(subviews))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (subview, height) in zip(subviews, heights(subviews, width: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height)
            )
            y += height + RiftDesign.Spacing.m
        }
    }

    private func gaps(_ subviews: Subviews) -> CGFloat {
        CGFloat(max(0, subviews.count - 1)) * RiftDesign.Spacing.m
    }

    private func heights(_ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        let natural = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        guard let room else { return natural }
        func total(_ part: Part) -> CGFloat {
            zip(subviews, natural).filter { $0.0[Part.self] == part }.map(\.1).reduce(0, +)
        }
        let shared = ConnectionAlertHeights(
            room: (room - total(.fixed) - gaps(subviews)).rounded(.down),
            details: total(.details), developerText: total(.developerText)
        )
        return zip(subviews, natural).map { subview, height in
            switch subview[Part.self] {
            case .fixed: height
            case .details: shared.details
            case .developerText: shared.developerText
            }
        }
    }
}

/// The parts above the buttons, then the buttons, which always show.
struct ConnectionAlertFrame: Layout {
    let maximumHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = heights(subviews, width: proposal.width)
        return CGSize(width: proposal.width ?? 0, height: heights.parts + RiftDesign.Spacing.l + heights.buttons)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = heights(subviews, width: bounds.width)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: heights.parts))
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
            proposal: ProposedViewSize(width: bounds.width, height: heights.buttons)
        )
    }

    private func heights(_ subviews: Subviews, width: CGFloat?) -> (parts: CGFloat, buttons: CGFloat) {
        let buttons = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let room = maximumHeight - RiftDesign.Spacing.l - buttons
        let parts = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: room)).height
        return (min(parts, room), buttons)
    }
}

/// Holds its content to a height. A `ConnectionAlertScrolling` inside gives up
/// the room.
struct ConnectionAlertHeightLimit: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let natural = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let limit = min(maximum, proposal.height ?? .infinity)
        guard natural.height > limit else { return natural }
        return content.sizeThatFits(ProposedViewSize(width: proposal.width, height: limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Shows its content whole, or scrolls it when there isn't the height.
struct ConnectionAlertScrolling<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView {
                // Room for the scroller, which can always be showing.
                content.padding(.trailing, RiftDesign.Spacing.m)
            }
            .scrollIndicatorsFlash(onAppear: true)
        }
    }
}
