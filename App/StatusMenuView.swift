import AppKit
import RiftControl
import SwiftUI

/// Rift's icon in the menu bar and its menu.
///
/// The menu is an `NSMenu` because SwiftUI's menu style for `MenuBarExtra`
/// opens with what it showed last and says nothing when it opens, so it
/// can't read recent connections or work out the time a rule has left.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    static let shared = StatusMenuController()

    private var statusItem: NSStatusItem?
    private var model: StatusMenuModel?
    private var actions: StatusMenuActions?
    private let menu = NSMenu()
    /// Counts openings, so what follows changes for one opening stops with it.
    private var opening = 0
    private var isOpen = false
#if DEBUG
    private var previewMenu: NSMenu?
#endif

    func start(session: AppSession) {
        guard statusItem == nil else { return }
        let model = StatusMenuModel(session: session)
        self.model = model
        actions = StatusMenuActions(model: model)
        menu.autoenablesItems = false
        menu.delegate = self
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.menu = menu
        statusItem = item
        track { true } _: { [weak self] in self?.updateIcon(session) }
        track { true } _: { [weak model] in
            _ = session.controlPlane.desiredPolicyTuple
            Task { await model?.loadConfiguration() }
        }
#if DEBUG
        if session.isUIFixture { previewOnLaunch() }
#endif
    }

    /// Runs `body` now, and again whenever something it read changes, until
    /// `condition` is false.
    private func track(_ condition: @escaping @MainActor () -> Bool, _ body: @escaping @MainActor () -> Void) {
        withObservationTracking {
            if condition() { body() }
        } onChange: { [weak self] in
            Task { @MainActor in self?.track(condition, body) }
        }
    }

    // MARK: Icon

    /// The everyday state is Rift's own mark. Anything else changes shape, so
    /// a different mode or a problem stands out in the menu bar.
    private func updateIcon(_ session: AppSession) {
        let symbol = session.statusSymbolName
        let label = session.isUIFixture ? String(localized: "Rift preview") : session.statusAccessibilityLabel
        let image = symbol == "eye"
            ? RiftMark.menuBarImage : NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.setAccessibilityLabel(label)
    }

    // MARK: Opening

    func menuNeedsUpdate(_ menu: NSMenu) { update() }

    func menuWillOpen(_ menu: NSMenu) {
        guard let model else { return }
        isOpen = true
        opening += 1
        let current = opening
        let controller = model.session.controlPlane
        controller.monitorDidAppear(menu: true)
        Task { await model.loadRecentlyBlocked() }
        let isCurrent = { @MainActor [weak self] in self?.isOpen == true && self?.opening == current }
        track(isCurrent) { [weak self] in self?.update() }
        // Once the list has something in it, it stays as it is until the menu
        // closes, so a new entry can't move under the pointer.
        track(isCurrent) { [weak model] in
            _ = controller.visualActivityRevision
            guard let model, model.recentlyBlocked.isEmpty else { return }
            Task { await model.loadRecentlyBlocked() }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard isOpen, let model else { return }
        isOpen = false
        model.session.monitorDidDisappear(menu: true)
        Task { @MainActor [weak self] in
            // The chosen command runs after this and still needs its connection.
            try? await Task.sleep(for: .seconds(1))
            if self?.isOpen == false { model.releaseActivity() }
        }
    }

    // MARK: Items

    private func update() {
        guard let model else { return }
        var entries: [(id: String, item: StatusMenu.Item?)] = []
        for section in model.menu.sections {
            if !entries.isEmpty, let first = section.first { entries.append(("separator.\(first.id)", nil)) }
            entries += section.map { ($0.id, $0) }
        }
        fill(menu, with: entries)
    }

    /// Changes items in place, so an open menu keeps its highlighted item and
    /// open submenu.
    private func fill(_ menu: NSMenu, with entries: [(id: String, item: StatusMenu.Item?)]) {
        let wanted = Set(entries.map(\.id))
        for item in menu.items where !wanted.contains(item.identifier?.rawValue ?? "") { menu.removeItem(item) }
        for (index, entry) in entries.enumerated() {
            let existing = menu.items.first { $0.identifier?.rawValue == entry.id }
            let item = existing ?? (entry.item == nil ? .separator() : NSMenuItem())
            if existing == nil {
                item.identifier = NSUserInterfaceItemIdentifier(entry.id)
                menu.insertItem(item, at: index)
            } else if menu.index(of: item) != index {
                menu.removeItem(item)
                menu.insertItem(item, at: index)
            }
            if let value = entry.item { configure(item, with: value) }
        }
    }

    private func configure(_ item: NSMenuItem, with value: StatusMenu.Item) {
        item.title = value.title
        item.subtitle = value.detail
        item.toolTip = value.help
        item.state = value.isChecked ? .on : .off
        item.isEnabled = value.isEnabled
        item.keyEquivalent = value.shortcut ?? ""
        item.representedObject = value.command
        guard !value.submenu.isEmpty else {
            item.submenu = nil
            item.target = self
            item.action = value.command == nil ? nil : #selector(choose)
            return
        }
        let submenu = item.submenu ?? NSMenu()
        submenu.autoenablesItems = false
        if item.submenu == nil { item.submenu = submenu }
        fill(submenu, with: value.submenu.map { ($0.id, $0) })
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? StatusMenu.Command else { return }
        actions?.run(command)
    }
}

#if DEBUG
extension StatusMenuController {
    /// Opens the real menu or runs one of its commands, for screenshots.
    private func previewOnLaunch() {
        Task { @MainActor in
            await model?.loadRecentlyBlocked()
            try? await Task.sleep(for: .seconds(1.5))
            if let command = FixturePreviewOptions.statusMenuCommand { actions?.run(command) }
            guard let name = FixturePreviewOptions.openStatusMenu else { return }
            update()
            var shown = menu
            for id in name.split(separator: "/") {
                shown = shown.items.first { $0.identifier?.rawValue.hasPrefix(id) == true }?.submenu ?? shown
            }
            // A menu holds up the main queue when it opens from it, so open it
            // from the run loop, as a click does.
            previewMenu = shown
            let timer = Timer(timeInterval: 0.01, repeats: false) { _ in
                MainActor.assumeIsolated { StatusMenuController.shared.openPreviewMenu() }
            }
            RunLoop.main.add(timer, forMode: .default)
        }
    }

    private func openPreviewMenu() {
        let window = NSApplication.shared.windows.first { $0.isVisible && $0.frame.width > 300 }
        guard let view = window?.contentView else { return }
        // A menu that belongs to the menu bar doesn't open anywhere else.
        statusItem?.menu = nil
        defer { statusItem?.menu = menu }
        _ = previewMenu?.popUp(
            positioning: nil, at: NSPoint(x: 60, y: view.isFlipped ? 60 : view.bounds.height - 60), in: view
        )
    }
}

/// The menu as text, for reading every item of a state at once.
struct StatusMenuFixtureHost: View {
    @State private var model: StatusMenuModel

    init(session: AppSession) { _model = State(initialValue: StatusMenuModel(session: session)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(model.menu.sections.enumerated()), id: \.offset) { index, section in
                    if index > 0 { Divider().padding(.vertical, 4) }
                    ForEach(section) { row($0, depth: 0) }
                }
            }
            .frame(width: 420)
            .padding()
        }
        .frame(minWidth: 480, minHeight: 640)
        .task {
            await model.loadConfiguration()
            await model.loadRecentlyBlocked()
        }
    }

    private func row(_ item: StatusMenu.Item, depth: Int) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(item.isChecked ? "✓" : " ").frame(width: 14)
                Text([item.title, item.detail].compactMap { $0 }.joined(separator: "  –  "))
                Spacer()
                if let shortcut = item.shortcut { Text("⌘\(shortcut.uppercased())") }
            }
            .foregroundStyle(item.isEnabled ? .primary : .secondary)
            ForEach(item.submenu) { row($0, depth: depth + 1).padding(.leading, 20) }
        })
    }
}
#endif
