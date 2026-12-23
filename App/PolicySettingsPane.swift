import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// Settings › Profiles & Blocklists.
struct PolicySettingsPane: View {
    let controlPlane: ControlPlaneController
    @Binding var definitions: SettingsDefinitions
    @Binding var message: SettingsMessage?
    let reload: @MainActor () async -> Void
    @State private var pendingMode: OperationMode?
    @State private var pendingModeProfile: PolicyProfile?
    @State private var pendingRemoval: PendingRemoval?
    /// The question open for a name or address, and what's typed in it.
    @State private var form: DefinitionForm?
    @State private var name = ""
    @State private var note = ""
    @State private var address = ""
    @State private var isSubscribing = false
    @State private var blocklistEntry = ""
    @State private var entryImpact: BlocklistEntryImpact?
    /// Other entries that also block what was checked.
    @State private var otherCoveringEntries: [BlocklistEntry] = []
    @State private var pendingDisableImpact: BlocklistEntryImpact?

    private var subscriptions: BlocklistSubscriptions { .shared }

    var body: some View {
        Form {
            profilesSection
            groupsSection
            blocklistsSection
            entrySection
        }
        .modifier(ModeChangeConfirmation(pendingMode: $pendingMode) { mode in
            if let pendingModeProfile { updateProfileMode(pendingModeProfile, mode: mode) }
        })
        .alert(
            pendingRemoval.map { String(localized: "Remove “\($0.name)”?") } ?? "",
            isPresented: isPresented($pendingRemoval), presenting: pendingRemoval
        ) { removal in
            Button(removal.action, role: .destructive, action: removal.confirm)
            Button("Cancel", role: .cancel) {}
        } message: { removal in
            Text(removal.message)
        }
        .alert(
            pendingDisableImpact.map { String(localized: "Turn off “\($0.entry.description)” in all blocklists?") } ?? "",
            isPresented: isPresented($pendingDisableImpact), presenting: pendingDisableImpact
        ) { impact in
            Button("Turn Off", role: .destructive) { setEntryOverride(impact, disabled: true) }
            Button("Cancel", role: .cancel) {}
        } message: { impact in
            Text(entryImpactSummary(impact))
        }
        .alert(form?.title ?? "", isPresented: isPresented($form), presenting: form) { form in
            TextField("Name", text: $name)
            if case .editGroup = form { TextField("Note", text: $note) }
            if case .subscribe = form { TextField("Web address", text: $address, prompt: Text("https://example.com/list.txt")) }
            Button(form.action) { submit(form) }
            Button("Cancel", role: .cancel) {}
        } message: { form in
            if case .subscribe = form {
                Text("Rift checks the list for changes once a day. Its server sees your IP address.")
            }
        }
    }

    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    // MARK: Sections

    private var profilesSection: some View {
        Section("Profiles") {
            Picker("Active profile", selection: Binding(
                get: { definitions.activeProfileID },
                set: { value in
                    definitions.activeProfileID = value
                    perform(String(localized: "Couldn’t switch profiles. Try again.")) {
                        try await controlPlane.activateProfile(value)
                    }
                }
            )) {
                Text("None").tag(UUID?.none)
                ForEach(definitions.profiles) { Text($0.name).tag(Optional($0.id)) }
            }
            ForEach(definitions.profiles) { profile in
                LabeledContent {
                    Text(profile.operationModeOverride?.displayName ?? String(localized: "Default mode"))
                    actions(for: profile.name) {
                        Picker("Mode", selection: Binding(
                            get: { profile.operationModeOverride }, set: { chooseMode($0, for: profile) }
                        )) {
                            Text("Default Mode").tag(OperationMode?.none)
                            Divider()
                            ForEach(OperationMode.choices, id: \.self) { Text($0.displayName).tag(Optional($0)) }
                        }
                        Button("Rename…") { open(.renameProfile(profile)) }
                        Divider()
                        Button("Remove and Keep Rules") { removeProfile(profile, deletingRules: false) }
                        Button("Remove and Delete Rules…", role: .destructive) {
                            pendingRemoval = PendingRemoval(
                                name: profile.name,
                                message: String(localized: "This deletes the rules in this profile. Open connections aren’t affected."),
                                action: String(localized: "Remove and Delete Rules")
                            ) { removeProfile(profile, deletingRules: true) }
                        }
                    }
                } label: {
                    Text(profile.name)
                }
            }
            HStack {
                Spacer()
                Button("Add Profile…") { open(.addProfile) }
            }
        }
    }

    private var groupsSection: some View {
        Section("Rule Groups") {
            ForEach(definitions.groups) { group in
                LabeledContent {
                    actions(for: group.name) {
                        Button("Edit…") { open(.editGroup(group)) }
                        Divider()
                        Button("Remove and Keep Rules") { removeGroup(group, deletingRules: false) }
                        Button("Remove and Delete Rules…", role: .destructive) {
                            pendingRemoval = PendingRemoval(
                                name: group.name,
                                message: String(localized: "This deletes the rules in this group. Open connections aren’t affected."),
                                action: String(localized: "Remove and Delete Rules")
                            ) { removeGroup(group, deletingRules: true) }
                        }
                    }
                    toggle(group.name, isOn: group.isEnabled) { setGroup(group, enabled: $0) }
                } label: {
                    Text(group.name)
                }
            }
            HStack {
                Spacer()
                Button("Add Group…") { open(.addGroup) }
            }
        }
    }

    private var blocklistsSection: some View {
        Section {
            ForEach(definitions.blocklists) { source in
                LabeledContent {
                    if subscriptions.refreshing.contains(source.id) { ProgressView().controlSize(.small) }
                    actions(for: source.name) {
                        BlocklistSubscriptionActions(sourceID: source.id, reload: reload, message: $message)
                        Button("Remove…", role: .destructive) {
                            pendingRemoval = PendingRemoval(
                                name: source.name,
                                message: String(localized: "This removes the blocklist and its rules. Open connections aren’t affected."),
                                action: String(localized: "Remove Blocklist")
                            ) { removeBlocklist(source) }
                        }
                    }
                    toggle(source.name, isOn: source.status == .active) { setBlocklist(source, enabled: $0) }
                } label: {
                    Text(source.name)
                    BlocklistDetail(source: source)
                }
            }
            HStack {
                Spacer()
                if isSubscribing { ProgressView().controlSize(.small) }
                if subscriptions.items.count > 1 {
                    Button("Update All") {
                        Task { @MainActor in
                            let result = await subscriptions.refreshAll()
                            let failed = subscriptions.items.values.contains { $0.lastFailure != nil }
                            message = SettingsMessage(result, isProblem: failed)
                            await reload()
                        }
                    }
                    .disabled(!subscriptions.refreshing.isEmpty)
                }
                Button("Import…") { open(.importBlocklist) }
                    .help("Import a hosts file, a list of names or addresses, an Adblock list, or a .lsrules file that only blocks servers")
                Button("Subscribe…") { open(.subscribe) }
                    .disabled(isSubscribing)
            }
        } header: {
            Text("Blocklists")
        } footer: {
            Text("Blocklists apply to every account on this Mac. A hosts file blocks only the exact names in it. Other lists also block subdomains.")
        }
    }

    private var entrySection: some View {
        Section {
            HStack {
                TextField("Look up a blocked server", text: $blocklistEntry, prompt: Text("Name, IP address, or range"))
                    .onChange(of: blocklistEntry) { _, _ in
                        entryImpact = nil
                        otherCoveringEntries = []
                    }
                    .onSubmit(inspectBlocklistEntry)
                Button("Look Up", action: inspectBlocklistEntry)
                    .disabled(blocklistEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let entryImpact {
                LabeledContent {
                    if entryImpact.isDisabled {
                        Button("Turn On") { setEntryOverride(entryImpact, disabled: false) }
                    } else {
                        Button("Turn Off…") { pendingDisableImpact = entryImpact }
                    }
                } label: {
                    Text(entryImpact.entry.description)
                    Text(entryImpactSummary(entryImpact))
                }
            }
        }
    }

    private func actions(for name: String, @ViewBuilder _ items: () -> some View) -> some View {
        Menu("Actions", content: items)
            .fixedSize()
            .accessibilityLabel("Actions for \(name)")
    }

    private func toggle(_ name: String, isOn: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(name, isOn: Binding(get: { isOn }, set: set))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
    }

    // MARK: Names

    private func open(_ form: DefinitionForm) {
        switch form {
        case .addProfile, .addGroup: name = ""
        case .renameProfile(let profile): name = profile.name
        case .editGroup(let group):
            name = group.name
            note = group.note
        // What was typed stays, so an address with a mistake can be fixed.
        case .importBlocklist, .subscribe: if address.isEmpty { name = "" }
        }
        self.form = form
    }

    private func submit(_ form: DefinitionForm) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            message = SettingsMessage(String(localized: "Nothing changed, because the name was empty."))
            return
        }
        switch form {
        case .addProfile:
            perform(String(localized: "Couldn’t add the profile. Try another name.")) { try await controlPlane.createProfile(name: name) }
        case .renameProfile(let profile):
            perform(String(localized: "Couldn’t rename the profile. Try another name.")) {
                try await controlPlane.updateProfile(profile.id, name: name)
            }
        case .addGroup:
            perform(String(localized: "Couldn’t add the group. Try another name.")) { try await controlPlane.createLocalGroup(name: name) }
        case .editGroup(let group):
            let note = note
            perform(String(localized: "Couldn’t change the group. Try another name.")) {
                try await controlPlane.updateLocalGroup(group.id, name: name, note: note)
            }
        case .importBlocklist: importBlocklist(name: name)
        case .subscribe: subscribe(name: name)
        }
    }

    // MARK: Changes

    private func chooseMode(_ mode: OperationMode?, for profile: PolicyProfile) {
        if let mode, mode.needsConfirmation {
            pendingModeProfile = profile
            pendingMode = mode
        } else {
            updateProfileMode(profile, mode: mode)
        }
    }

    private func removeProfile(_ profile: PolicyProfile, deletingRules: Bool) {
        perform(String(localized: "Couldn’t remove the profile. It may contain protected or blocklist rules.")) {
            try await controlPlane.removeProfile(profile.id, deletingRules: deletingRules)
        }
    }

    private func updateProfileMode(_ profile: PolicyProfile, mode: OperationMode?) {
        perform(String(localized: "Couldn’t change the profile’s mode.")) {
            try await controlPlane.updateProfile(profile.id, operationModeOverride: .some(mode))
        }
    }

    private func setGroup(_ group: LocalRuleGroup, enabled: Bool) {
        perform(String(localized: "Couldn’t turn the group on or off.")) {
            try await controlPlane.setLocalGroup(group.id, enabled: enabled)
        }
    }

    private func removeGroup(_ group: LocalRuleGroup, deletingRules: Bool) {
        perform(String(localized: "Couldn’t remove the group. It may contain protected or blocklist rules.")) {
            try await controlPlane.removeLocalGroup(group.id, deletingRules: deletingRules)
        }
    }

    private func setBlocklist(_ source: BlocklistSource, enabled: Bool) {
        perform(String(localized: "Couldn’t turn the blocklist on or off.")) {
            try await controlPlane.setBlocklist(source.id, enabled: enabled)
        }
    }

    private func removeBlocklist(_ source: BlocklistSource) {
        perform(String(localized: "Couldn’t remove the blocklist.")) {
            let result = try await controlPlane.removeBlocklist(source.id)
            BlocklistSubscriptions.shared.forget(source.id)
            return result
        }
    }

    private func importBlocklist(name: String) {
        Task { @MainActor in
            do {
                guard let data = try await ArchiveFileAccess.open(maximumBytes: BlocklistParser.maximumBytes) else { return }
                let result = try await controlPlane.importBlocklist(data: data, name: name)
                message = SettingsMessage(result.message, isProblem: result.requiresAttention)
            } catch LSRulesFileError.hasOtherRules(let count) {
                message = SettingsMessage(String(localized: "This file has \(count) rules that do more than block servers. Import it with Import Rules on the Rules page."))
            } catch LSRulesFileError.malformedEntry(let entry) {
                message = SettingsMessage(String(localized: "The blocklist wasn’t imported, because “\(DisplaySanitizer.plainText(entry))” isn’t a valid name or address."))
            } catch {
                message = SettingsMessage(error, fallback: String(localized: "Couldn’t import the blocklist. Your rules haven’t changed."))
            }
            await reload()
        }
    }

    private func subscribe(name: String) {
        isSubscribing = true
        let address = address
        Task { @MainActor in
            defer { isSubscribing = false }
            do {
                let result = try await subscriptions.subscribe(address: address, name: name)
                message = SettingsMessage(result.message, isProblem: result.requiresAttention)
                self.address = ""
                self.name = ""
            } catch {
                message = SettingsMessage(
                    ConfigurationLock.message(for: error)
                        ?? String(localized: "Couldn’t subscribe. \(BlocklistSubscriptions.message(for: error))")
                )
            }
            await reload()
        }
    }

    private func inspectBlocklistEntry() {
        Task { @MainActor in
            do {
                try await loadEntryImpacts()
                if entryImpact == nil { message = SettingsMessage(String(localized: "None of your blocklists block that server."), isProblem: false) }
            } catch {
                entryImpact = nil
                otherCoveringEntries = []
                message = SettingsMessage(String(localized: "Enter one name, IP address, or IP range."))
            }
        }
    }

    private func setEntryOverride(_ impact: BlocklistEntryImpact, disabled: Bool) {
        Task { @MainActor in
            do {
                let result = try await controlPlane.setBlocklistEntryOverride(
                    impact.entry, disabled: disabled
                )
                message = SettingsMessage(result)
                await reload()
                try await loadEntryImpacts()
            } catch {
                message = SettingsMessage(error, fallback: String(localized: "Couldn’t change that entry. Try again."))
                await reload()
            }
        }
    }

    private func loadEntryImpacts() async throws {
        let impacts = try await controlPlane.blocklistEntryImpacts(blocklistEntry)
        entryImpact = impacts.first
        otherCoveringEntries = impacts.dropFirst().map(\.entry)
    }

    /// Which lists have the entry, and what else blocks the same server.
    private func entryImpactSummary(_ impact: BlocklistEntryImpact) -> String {
        let names = impact.sourceNames.prefix(3).map { DisplaySanitizer.plainText($0) }
        let extra = impact.sourceNames.count - names.count
        let lists = names.joined(separator: ", ") + (extra > 0 ? " +\(extra)" : "")
        let state = impact.isDisabled
            ? String(localized: "Off in \(lists).") : String(localized: "Blocked by \(lists).")
        guard !otherCoveringEntries.isEmpty else { return state }
        let others = otherCoveringEntries.prefix(2).map(\.description).joined(separator: ", ")
            + (otherCoveringEntries.count > 2 ? " +\(otherCoveringEntries.count - 2)" : "")
        return "\(state) " + String(localized: "Also blocked by the entries \(others).")
    }

    private func perform(
        _ failureMessage: String,
        operation: @escaping @MainActor () async throws -> ConfigurationMutationResult
    ) {
        Task { @MainActor in
            do {
                let result = try await operation()
                message = SettingsMessage(result)
            } catch {
                message = SettingsMessage(error, fallback: failureMessage)
            }
            await reload()
        }
    }
}

/// A removal waiting for confirmation, worded like the same action on the
/// Rules page.
private struct PendingRemoval {
    let name: String
    let message: String
    let action: String
    let confirm: () -> Void
}

/// What an alert with a name in it is for.
private enum DefinitionForm {
    case addProfile, renameProfile(PolicyProfile), addGroup, editGroup(LocalRuleGroup), importBlocklist, subscribe

    var title: String {
        switch self {
        case .addProfile: String(localized: "Add Profile")
        case .renameProfile: String(localized: "Rename Profile")
        case .addGroup: String(localized: "Add Group")
        case .editGroup: String(localized: "Edit Group")
        case .importBlocklist: String(localized: "Import Blocklist")
        case .subscribe: String(localized: "Subscribe to Blocklist")
        }
    }

    var action: String {
        switch self {
        case .addProfile, .addGroup: String(localized: "Add")
        case .renameProfile, .editGroup: String(localized: "Save")
        case .importBlocklist: String(localized: "Choose File…")
        case .subscribe: String(localized: "Subscribe")
        }
    }
}
