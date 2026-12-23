import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// A sheet about rules: a title, fields in columns, a line about the result,
/// and the buttons at the bottom right.
struct RuleSheet<Fields: View, Footer: View>: View {
    let title: String
    let confirmTitle: String
    /// Why the confirm button is off, shown as its tooltip.
    var disabledReason: String?
    var isWorking = false
    var width: CGFloat = 440
    let confirm: () -> Void
    let cancel: () -> Void
    @ViewBuilder let fields: Fields
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.l) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Form { fields }
                .formStyle(.columns)
                .modifier(EqualMenuWidths())
            footer
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(disabledReason != nil || isWorking)
                    .help(disabledReason ?? "")
            }
        }
        .padding(20)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension RuleSheet where Footer == EmptyView {
    init(
        title: String,
        confirmTitle: String,
        disabledReason: String? = nil,
        isWorking: Bool = false,
        width: CGFloat = 440,
        confirm: @escaping () -> Void,
        cancel: @escaping () -> Void,
        @ViewBuilder fields: () -> Fields
    ) {
        self.init(
            title: title, confirmTitle: confirmTitle, disabledReason: disabledReason, isWorking: isWorking,
            width: width, confirm: confirm, cancel: cancel, fields: fields, footer: { EmptyView() }
        )
    }
}

/// Makes every pop-up menu as wide as the text fields. macOS 26 and later size
/// each one to its own text.
private struct EqualMenuWidths: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) { content.buttonSizing(.flexible) } else { content }
    }
}

/// Something wrong with a field, on the line below it.
struct RuleProblemLabel: View {
    let message: String

    init(_ message: String) { self.message = message }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RiftDesign.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .accessibilityLabel("Problem")
            Text(message)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// An app in the rule editor's App menu.
struct RuleAppChoice: Identifiable {
    let process: ProcessCondition
    let title: String
    let icon: NSImage?
    var id: ProcessCondition { process }
}

/// The fields of the rule editor.
struct RuleEditorForm: View {
    @Binding var fields: RuleEditorFields
    @Binding var showingAdvanced: Bool
    /// The problem to show beside its field.
    let problem: RuleEditorProblem?
    /// Why the last chosen app can't be used.
    let appProblem: String?
    let apps: [RuleAppChoice]
    let permitsSystem: Bool
    let profiles: [PolicyProfile]
    let groups: [LocalRuleGroup]
    let chooseApp: () -> Void

    private enum AppTag: Hashable {
        case app(ProcessCondition)
        case choose
    }

    var body: some View {
        Picker("App:", selection: app) {
            Text("Any App").tag(AppTag.app(.anyProcess))
            Divider()
            ForEach(apps) { choice in
                Label {
                    Text(choice.title)
                } icon: {
                    if let icon = choice.icon { Image(nsImage: icon) }
                }
                .tag(AppTag.app(choice.process))
            }
            Divider()
            Text("Choose…").tag(AppTag.choose)
        }
        if let appProblem {
            RuleProblemLabel(appProblem)
        } else {
            message(.app)
        }
        Picker("Action:", selection: $fields.action) {
            ForEach(RuleEditorFields.Action.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Picker("Server:", selection: $fields.serverKind) {
            ForEach(serverKinds, id: \.self) { Text($0.title).tag($0) }
        }
        if fields.serverKind.isTyped {
            TextField("Names or addresses", text: $fields.servers, prompt: Text(serverPrompt), axis: .vertical)
                .labelsHidden()
                .lineLimit(1...4)
                .help("Separate servers with commas")
            message(.server)
        }
        Picker("Direction:", selection: $fields.direction) {
            ForEach([DirectionCondition.outgoing, .incoming, .bidirectional], id: \.self) { Text($0.title).tag($0) }
        }
        message(.direction)
        Picker("Duration:", selection: $fields.duration) {
            ForEach(AlertLifetime.allCases.filter { $0 != .once }.reversed()) { lifetime in
                Text(lifetime.menuTitle).tag(RuleEditorFields.Duration.lasting(lifetime))
            }
            Divider()
            Text("Until…").tag(RuleEditorFields.Duration.until)
        }
        if fields.duration == .until {
            DatePicker("Ends", selection: $fields.expiry)
                .labelsHidden()
            message(.duration)
        }
        DisclosureGroup("Advanced", isExpanded: $showingAdvanced) { EmptyView() }
        if showingAdvanced {
            RuleEditorAdvancedSection(
                fields: $fields, problem: problem, permitsSystem: permitsSystem,
                profiles: profiles, groups: groups
            )
        }
    }

    private var app: Binding<AppTag> {
        Binding {
            .app(fields.process)
        } set: { tag in
            switch tag {
            case .app(let process): fields.process = process
            case .choose: chooseApp()
            }
        }
    }

    /// Subdomains need the list of domain suffixes, so without it they're
    /// offered only to a rule that already uses them.
    private var serverKinds: [RuleEditorFields.ServerKind] {
        RuleEditorFields.ServerKind.allCases.filter {
            $0 != .domains || PublicSuffixList.shared.isAvailable || fields.serverKind == .domains
        }
    }

    private var serverPrompt: String {
        fields.serverKind == .domains
            ? String(localized: "slack.com") : String(localized: "www.slack.com or 198.51.100.7")
    }

    @ViewBuilder
    private func message(_ field: RuleEditorProblem.Field) -> some View {
        if let problem, problem.field == field {
            RuleProblemLabel(problem.message)
        }
    }
}
