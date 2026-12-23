import RiftControl
import RiftIPC
import AppKit
import Foundation
import SwiftUI

/// An alert's window. Its minimize button swaps it for Rift's own small panel,
/// because a window in the Dock is easy to miss while its connection waits.
final class ConnectionAlertPanel: NSPanel {
    var minimize: (() -> Void)?
    /// The small panel sits at the right of the screen, so it grows to the left
    /// when a longer question needs the room.
    var growsLeft = false
    private(set) var clickRun = ConnectionAlertClickRun()

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { clickRun.mouseDown(count: event.clickCount, at: event.date) }
        super.sendEvent(event)
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var frame = frameRect
        if growsLeft, isVisible, frame.width != self.frame.width { frame.origin.x = self.frame.maxX - frame.width }
        // A taller alert moves up rather than put its buttons below the screen.
        if isVisible, frame.height > self.frame.height, let area = screen?.visibleFrame, frame.minY < area.minY {
            frame.origin.y = min(area.minY, area.maxY - frame.height)
        }
        super.setFrame(frame, display: flag)
    }

    override func miniaturize(_ sender: Any?) { minimize?() }
    override func performMiniaturize(_ sender: Any?) { minimize?() }
}

extension NSEvent {
    var date: Date { Date(timeIntervalSinceNow: timestamp - ProcessInfo.processInfo.systemUptime) }
}

/// Shows a waiting connection: the oldest, unless another one was chosen. The
/// panel has no close button, because closing it would look like dismissing
/// the alert while the connection is quietly allowed at the deadline. It can
/// be minimized to a small panel that still counts down.
@MainActor
final class PromptPanelController {
    static let shared = PromptPanelController()
    static let keepMinimizedKey = "alertsKeepMinimized"

    private var panel: ConnectionAlertPanel?
    private var host: NSHostingController<AnyView>?
    private var presentedNonce: UUID?
    private var presentedMinimized = false
    /// The connection picked from "more waiting", while it's still waiting.
    private var chosenNonce: UUID?
    private var minimized = false
    private var lastInput: (prompts: [PromptRequest], controller: ControlPlaneController, artworkStore: ApplicationArtworkStore)?
    /// Answers Block for a connection nobody answered, when Settings › Alerts
    /// says to and the filter is too old to do it itself.
    private var timeoutAnswers: [UUID: Task<Void, Never>] = [:]
    private(set) var decisions = UnansweredAlertDecisions()
    /// The screen the alert is on, which limits its height.
    var screen: NSScreen? { panel?.screen ?? NSScreen.main }
    /// Connections the person is answering right now, which Rift leaves to
    /// them. An answered alert stays open, so it can't be answered again.
    var answering: Set<UUID> = [] {
        didSet { panel?.standardWindowButton(.miniaturizeButton)?.isEnabled = canMinimize }
    }
    private var canMinimize: Bool { presentedNonce.map { !answering.contains($0) } ?? false }

    /// Whether the frontmost app has a window covering a whole screen. Reads
    /// only window sizes and owners, which needs no permission.
    static func frontmostAppIsFullScreen() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return false }
        let screens = NSScreen.screens.map(\.frame.size)
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return screens.contains { abs($0.width - rect.width) < 1 && abs($0.height - rect.height) < 1 }
        }
    }

    func update(
        prompts: [PromptRequest],
        controller: ControlPlaneController,
        artworkStore: ApplicationArtworkStore
    ) {
        lastInput = (prompts, controller, artworkStore)
        scheduleTimeoutAnswers(prompts, controller: controller)
        guard let first = prompts.first else {
            closePanel()
            chosenNonce = nil
            minimized = false
            return
        }
        let next = prompts.first { $0.nonce == chosenNonce } ?? first
        if next.nonce != chosenNonce { chosenNonce = nil }
        // A new alert after none were waiting opens the way the person chose.
        // Over a full-screen app it arrives minimized, so it doesn't interrupt
        // whatever is on screen.
        if panel == nil {
            minimized = UserDefaults.standard.bool(forKey: Self.keepMinimizedKey) || Self.frontmostAppIsFullScreen()
        }
        let others = prompts.filter { $0.nonce != next.nonce }
        let view: AnyView
        if minimized {
            view = AnyView(ConnectionAlertMinimizedView(
                prompt: next, controller: controller, artworkStore: artworkStore,
                open: { [weak self] in self?.setMinimized(false) }
            ))
        } else {
            view = AnyView(ConnectionAlertView(
                prompt: next,
                others: others,
                choose: { [weak self] nonce in self?.choose(nonce) },
                controller: controller,
                artworkStore: artworkStore
            )
            // A new identity for each connection, so choices made for one
            // never carry over to the next.
            .id(next.nonce))
        }
        let title = Self.title(minimized: minimized, waiting: prompts.count)
        if presentedNonce == next.nonce, presentedMinimized == minimized, let host {
            host.rootView = view
            panel?.title = title
            return
        }
        if minimized, presentedMinimized, let host {
            // The small panel stays where it is while the waiting connection changes.
            host.rootView = view
            panel?.title = title
            presentedNonce = next.nonce
            return
        }
        closePanel()
#if DEBUG
        let host = NSHostingController(rootView: AlertFixture.looksActive ? AnyView(view.environment(\.controlActiveState, .key)) : view)
#else
        let host = NSHostingController(rootView: view)
#endif
        let panel = makePanel(host)
        panel.title = title
        self.panel = panel
        self.host = host
        presentedNonce = next.nonce
        presentedMinimized = minimized
        // The view sizes the panel, which has to happen before it's placed.
        panel.layoutIfNeeded()
        if minimized {
            place(panel, nearTopRightOf: NSScreen.main)
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
#if DEBUG
        if AlertFixture.minimizes, !minimized {
            Task {
                try? await Task.sleep(for: .seconds(1))
                panel.standardWindowButton(.miniaturizeButton)?.performClick(nil)
            }
        }
#endif
    }

    private func makePanel(_ host: NSViewController) -> ConnectionAlertPanel {
        let panel = ConnectionAlertPanel(
            contentRect: .zero,
            styleMask: minimized
                ? [.titled, .utilityWindow, .nonactivatingPanel]
                : [.titled, .miniaturizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // The connection keeps waiting while Rift is hidden, so the alert stays.
        panel.canHide = false
        panel.contentViewController = host
        panel.growsLeft = minimized
        if !minimized {
            panel.minimize = { [weak self] in
                guard let self, canMinimize else { return }
                setMinimized(true)
            }
        }
        return panel
    }

    private static func title(minimized: Bool, waiting: Int) -> String {
        guard minimized, waiting > 1 else { return "Rift" }
        return String(localized: "Rift: \(waiting) Connections Waiting")
    }

    /// Shows the whole alert, from the menu bar's Review Waiting Connections.
    func bringForward() {
        if minimized { setMinimized(false) }
        panel?.orderFrontRegardless()
    }

    private func setMinimized(_ value: Bool) {
        guard minimized != value else { return }
        minimized = value
        refresh()
    }

    private func choose(_ nonce: UUID) {
        chosenNonce = nonce
        refresh()
    }

    private func refresh() {
        guard let lastInput else { return }
        update(prompts: lastInput.prompts, controller: lastInput.controller, artworkStore: lastInput.artworkStore)
    }

    private func scheduleTimeoutAnswers(_ prompts: [PromptRequest], controller: ControlPlaneController) {
        let waiting = Set(prompts.map(\.nonce))
        for (nonce, task) in timeoutAnswers where !waiting.contains(nonce) {
            task.cancel()
            timeoutAnswers.removeValue(forKey: nonce)
        }
        answering.formIntersection(waiting)
        decisions.keepOnly(waiting)
        for prompt in prompts where timeoutAnswers[prompt.nonce] == nil {
            timeoutAnswers[prompt.nonce] = Task { [weak self, weak controller] in
                let wait = prompt.deadline.timeIntervalSinceNow - UnansweredAlertOutcome.appBlockLead
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, let self else { return }
                let blocks = ConnectionAlertCountdown.blocksUnanswered && !answering.contains(prompt.nonce)
                guard decisions.decide(prompt, blocksUnanswered: blocks, now: Date()) == .blockedByApp,
                      let controller else { return }
                do {
                    try await controller.answerOnce(prompt, action: .deny)
                } catch {
                    // Unless the connection was answered meanwhile, say that
                    // it's going to be allowed after all.
                    guard controller.pendingPrompts.contains(where: { $0.nonce == prompt.nonce }) else { return }
                    decisions.blockFailed(prompt)
                    controller.actionResults.post(
                        String(localized: "Rift couldn’t block a connection you didn’t answer, so it will be allowed."),
                        tone: .failure
                    )
                }
            }
        }
    }

    private func place(_ panel: NSPanel, nearTopRightOf screen: NSScreen?) {
        guard let frame = screen?.visibleFrame else {
            panel.center()
            return
        }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: frame.maxX - size.width - 16,
            y: frame.maxY - size.height - 16
        ))
    }

    private func closePanel() {
        panel?.close()
        panel = nil
        host = nil
        presentedNonce = nil
    }
}
