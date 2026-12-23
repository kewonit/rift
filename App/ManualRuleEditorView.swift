import AppKit
import RiftControl
import RiftCore
import SwiftUI
import UniformTypeIdentifiers

/// The sheet that adds a rule or edits one.
struct ManualRuleEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.filterSupportsExtendedRules) private var filterSupportsExtendedRules
    let initial: Rule?
    let identities: [RuleIdentityChoice]
    let groups: [LocalRuleGroup]
    let profiles: [PolicyProfile]
    let previewEnvironment: RulePreviewEnvironment?
    let artworkStore: ApplicationArtworkStore
    let save: (ManualRuleDraft) async -> Bool
    @State private var fields: RuleEditorFields
    @State private var showingAdvanced: Bool
    @State private var chosenApps: [RuleIdentityChoice] = []
    @State private var chosenNames: [ProcessIdentity: String] = [:]
    @State private var artwork: [ProcessIdentity: ApplicationArtwork] = [:]
    /// The problem shown beside its field.
    @State private var shownProblem: RuleEditorProblem?
    @State private var appProblem: String?
    @State private var saveProblem: String?
    @State private var conflict: RuleConflict?
    @State private var saving = false
    @State private var pendingException: ManualRuleDraft?
    /// The time the sheet opened. The rule on screen is worked out from it, so
    /// it doesn't change by itself.
    @State private var openedAt = Date()

    init(
        initial: Rule? = nil,
        identities: [RuleIdentityChoice],
        groups: [LocalRuleGroup],
        profiles: [PolicyProfile],
        previewEnvironment: RulePreviewEnvironment?,
        artworkStore: ApplicationArtworkStore,
        fields: RuleEditorFields? = nil,
        save: @escaping (ManualRuleDraft) async -> Bool
    ) {
        self.initial = initial
        self.identities = identities
        self.groups = groups
        self.profiles = profiles
        self.previewEnvironment = previewEnvironment
        self.artworkStore = artworkStore
        self.save = save
        let fields = fields ?? RuleEditorFields(rule: initial)
        _fields = State(initialValue: fields)
        _showingAdvanced = State(initialValue: fields.usesAdvanced)
    }

    var body: some View {
        RuleSheet(
            title: initial == nil ? String(localized: "Add Rule") : String(localized: "Edit Rule"),
            confirmTitle: initial == nil ? String(localized: "Add Rule") : String(localized: "Save"),
            disabledReason: problem?.message,
            isWorking: saving,
            confirm: persist,
            cancel: { dismiss() }
        ) {
            RuleEditorForm(
                fields: $fields,
                showingAdvanced: $showingAdvanced,
                problem: shownProblem,
                appProblem: appProblem,
                apps: appChoices,
                permitsSystem: permitsSystem,
                profiles: profiles,
                groups: groups,
                chooseApp: { Task { chooseApp() } }
            )
        } footer: {
            if summary != nil || warning != nil { RuleEditorSummary(sentence: summary, warning: warning) }
        }
        .onChange(of: fields) { old, new in
            saveProblem = nil
            if old.process != new.process {
                appProblem = nil
                if new.owner == .system, !permitsSystem { fields.owner = .authorizedUser }
            }
            if new.action != .allow, new.priority == .aboveBlocklists { fields.priority = .normal }
        }
        .task(id: problem) { await showProblem() }
        .task(id: draft) { await checkForConflict() }
        .task { await loadArtwork() }
        .confirmationDialog(
            "Allow this even if a blocklist blocks it?",
            isPresented: Binding(get: { pendingException != nil }, set: { if !$0 { pendingException = nil } }),
            titleVisibility: .visible,
            presenting: pendingException
        ) { draft in
            // Destructive, so a second or held Return doesn't press it.
            Button("Allow", role: .destructive) { performSave(draft) }
            Button("Cancel", role: .cancel) {}
        } message: { draft in
            Text(sentence(draft))
        }
    }

    // MARK: The rule

    private func makeDraft(now: Date) throws(RuleEditorProblem) -> ManualRuleDraft {
        try fields.draft(
            editing: initial, apps: availableApps,
            filterSupportsExtendedRules: filterSupportsExtendedRules, now: now
        )
    }

    private var draft: ManualRuleDraft? { try? makeDraft(now: openedAt) }

    private var problem: RuleEditorProblem? {
        do throws(RuleEditorProblem) {
            _ = try makeDraft(now: openedAt)
            return nil
        } catch {
            return error
        }
    }

    private func persist() {
        do throws(RuleEditorProblem) {
            let draft = try makeDraft(now: Date())
            if draft.priority == .elevatedUser { pendingException = draft } else { performSave(draft) }
        } catch {
            saveProblem = error.message
        }
    }

    private func performSave(_ draft: ManualRuleDraft) {
        saving = true
        Task {
            if await save(draft) {
                dismiss()
            } else {
                saveProblem = String(localized: "The rule wasn’t saved. Your rules may have changed. Try again.")
            }
            saving = false
        }
    }

    // MARK: Summary

    /// What the rule does, or what's missing. Nothing while a problem is shown
    /// beside its field.
    private var summary: String? {
        if let draft { return sentence(draft) }
        if problem == .noServer { return RuleEditorProblem.noServer.message }
        // An empty line keeps the sheet's height while someone is typing.
        return shownProblem == nil ? " " : nil
    }

    /// Waits for a pause in typing before it calls half a name a mistake. An
    /// empty field isn't one: the summary asks for a server instead.
    private func showProblem() async {
        guard let problem, problem != .noServer else {
            shownProblem = nil
            return
        }
        if shownProblem?.field != problem.field, problem.field == .server || problem.field == .port {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
        }
        shownProblem = problem
    }

    private var warning: String? {
        if let saveProblem { return saveProblem }
        if let problem, problem.field.isAdvanced, !showingAdvanced { return problem.message }
        guard let draft else { return nil }
        if let conflict {
            return conflict.message(
                for: draft,
                summary: sentence(draft),
                blocklists: { id in previewEnvironment?.configuration.blocklists.first { $0.id == id }?.name },
                sentence: { rule in
                    RulePlainLanguage.sentence(
                        rule, application: application(rule.process),
                        duration: rule.expiresAt.map { .until($0) } ?? .always
                    )
                }
            )
        }
        if draft.action == .notification(.notify), !UserDefaults.standard.bool(forKey: "notificationsEnabled") {
            return String(localized: "Notifications are off in Settings.")
        }
        return nil
    }

    private func sentence(_ draft: ManualRuleDraft) -> String {
        RulePlainLanguage.sentence(
            action: draft.action, application: application(draft.process), destination: draft.destination,
            transport: draft.transport, port: draft.port, direction: draft.direction,
            duration: fields.sentenceDuration
        )
    }

    private func checkForConflict() async {
        guard let draft, let previewEnvironment else {
            conflict = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return }
        let editingID = initial?.id
        let found = await Task.detached(priority: .userInitiated) {
            try? RuleImpactPreviewEvaluator.conflict(
                draft: draft, editingRuleID: editingID, environment: previewEnvironment
            )
        }.value
        if !Task.isCancelled { conflict = found }
    }

    // MARK: Apps

    private var availableApps: [RuleIdentityChoice] {
        let known = identities + chosenApps
        guard let initial, !known.contains(where: { $0.process == initial.process }) else { return known }
        return known + [RuleIdentityChoice(process: initial.process, permitsSystemOwner: initial.owner == .system)]
    }

    private var permitsSystem: Bool {
        availableApps.first { $0.process == fields.process }.map(RuleEditorFields.permitsSystem) ?? false
    }

    private var appChoices: [RuleAppChoice] {
        let choices = availableApps.filter { $0.process != .anyProcess }.map { choice in
            RuleAppChoice(
                process: choice.process,
                title: application(choice.process),
                icon: applicationIdentity(choice.process).flatMap { artwork[$0]?.menuIcon }
            )
        }
        // Two apps can share a name. Their signing identifiers tell them apart.
        let shared = Dictionary(grouping: choices, by: \.title).filter { $0.value.count > 1 }
        return choices.map { choice in
            guard shared[choice.title] != nil else { return choice }
            let title = "\(choice.title) (\(RuleWorkspacePresentation.process(choice.process)))"
            return RuleAppChoice(process: choice.process, title: title, icon: choice.icon)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func application(_ process: ProcessCondition) -> String {
        RulePlainLanguage.application(process) { identity in
            DisplaySanitizer.plainText(
                chosenNames[identity] ?? artwork[identity]?.displayName ?? MonitorQuery.identityLabel(identity)
            )
        }
    }

    /// Names and icons for the App menu, the chosen app first.
    private func loadArtwork() async {
        let selected = fields.process
        let processes = [selected] + availableApps.map(\.process).filter { $0 != selected }
        let identities = processes.prefix(ApplicationArtworkStore.maximumEntries / 2).flatMap(\.identities)
        for identity in identities where artwork[identity] == nil {
            guard !Task.isCancelled else { return }
            if let found = await artworkStore.artwork(for: identity) { artwork[identity] = found }
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        // Command-line tools too, which otherwise show up only after they connect.
        panel.allowedContentTypes = [.applicationBundle, .unixExecutable]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = String(localized: "Choose an app or a command-line tool.")
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            let identity = try? await Task.detached(priority: .userInitiated) {
                try StaticCodeIdentityResolver.identity(at: url)
            }.value
            guard let identity else {
                appProblem = String(localized: "Rift couldn’t verify that app, so it can’t make a rule for it.")
                return
            }
            let process = ProcessCondition.exact(identity)
            if !availableApps.contains(where: { $0.process == process }) {
                chosenApps.append(RuleIdentityChoice(process: process, permitsSystemOwner: false))
            }
            chosenNames[identity] = url.pathExtension == "app"
                ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
            artwork[identity] = await artworkStore.artwork(for: identity)
            fields.process = process
            appProblem = nil
        }
    }
}

private extension ApplicationArtwork {
    /// The icon at the size of a menu item.
    var menuIcon: NSImage? {
        let icon = image.copy() as? NSImage
        icon?.size = NSSize(width: 16, height: 16)
        return icon
    }
}
