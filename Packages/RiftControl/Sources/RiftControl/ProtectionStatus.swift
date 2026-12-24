import Foundation
import RiftCore
import RiftIPC

/// Everything Rift knows about its own state, gathered from the filter
/// lifecycle, the connection to the filter and the saved configuration.
public struct ProtectionInputs: Sendable, Equatable {
    public enum Controller: Sendable, Equatable {
        case starting
        case connected(ProviderReadiness)
        case unreachable
        case failed
    }

    public var isPreview: Bool
    public var buildCanFilter: Bool
    /// `nil` until macOS has reported the filter's status.
    public var lifecycle: LifecycleState?
    public var lifecycleTitle: String?
    public var controller: Controller
    public var filterServiceConfirmed: Bool
    public var hasActivePolicy: Bool
    public var desiredKnown: Bool
    public var rulesMatchDesired: Bool
    /// `nil` when the configuration can't be read.
    public var mode: OperationMode?
    public var configurationUnreadable: Bool
    public var waitingPrompts: Int
    /// macOS turned the filter off in System Settings, where Rift can't turn
    /// it back on. Only means something while `lifecycle` is `.disabled`.
    public var isOffInSystemSettings: Bool
    /// Waiting connections nobody answers are blocked, not allowed.
    public var unansweredBlocked: Bool
    /// Settings › Alerts says to block connections nobody answers.
    public var blocksUnanswered: Bool
    /// The filter says it's on, but no connection has reached Rift for a
    /// while although the network is up. See `FilterLiveness`.
    public var filterSilent: Bool

    public init(
        isPreview: Bool = false,
        buildCanFilter: Bool = true,
        lifecycle: LifecycleState? = nil,
        lifecycleTitle: String? = nil,
        controller: Controller = .starting,
        filterServiceConfirmed: Bool = false,
        hasActivePolicy: Bool = false,
        desiredKnown: Bool = false,
        rulesMatchDesired: Bool = false,
        mode: OperationMode? = nil,
        configurationUnreadable: Bool = false,
        waitingPrompts: Int = 0,
        isOffInSystemSettings: Bool = false,
        unansweredBlocked: Bool = false,
        blocksUnanswered: Bool = false,
        filterSilent: Bool = false
    ) {
        self.isPreview = isPreview
        self.buildCanFilter = buildCanFilter
        self.lifecycle = lifecycle
        self.lifecycleTitle = lifecycleTitle
        self.controller = controller
        self.filterServiceConfirmed = filterServiceConfirmed
        self.hasActivePolicy = hasActivePolicy
        self.desiredKnown = desiredKnown
        self.rulesMatchDesired = rulesMatchDesired
        self.mode = mode
        self.configurationUnreadable = configurationUnreadable
        self.waitingPrompts = waitingPrompts
        self.isOffInSystemSettings = isOffInSystemSettings
        self.unansweredBlocked = unansweredBlocked
        self.blocksUnanswered = blocksUnanswered
        self.filterSilent = filterSilent
    }
}

/// The single answer to "what is Rift doing right now?", shared by the Status
/// page, the menu bar and the main window so they can't disagree.
/// `riftctl status` prints it too, so its words come from `RiftLocale.bundle`.
public struct ProtectionStatus: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case preview
        case cannotFilter
        case checking
        case configurationUnreadable
        case setupNeeded
        case settingUp
        case needsApproval
        case filterTurnedOff
        case lifecycleProblem
        case connecting
        case unreachable
        case modeUnknown
        case allowingEverything
        case rulesAtRisk
        case rulesNotCurrent
        case filterSilent
        case waiting(Int)
        case active(OperationMode)
    }

    public enum Tone: Sendable, Equatable {
        /// Something can actually be blocked right now.
        case good
        /// Working as chosen, but not blocking by default.
        case neutral
        case attention
        case preview
    }

    public enum Traffic: Sendable, Equatable {
        case rulesApply
        case allAllowed
        case unknown
    }

    public enum Action: Sendable, Equatable {
        case setUp
        case openSystemSettings
        case turnOnFilter
        case tryAgain
        case showStatus
        case reviewWaiting
        case resumeRules

        public var title: String {
            switch self {
            case .setUp: String(localized: "Set Up Rift", bundle: RiftLocale.bundle)
            case .openSystemSettings: String(localized: "Open System Settings", bundle: RiftLocale.bundle)
            case .turnOnFilter: String(localized: "Turn On Filter", bundle: RiftLocale.bundle)
            case .tryAgain: String(localized: "Try Again", bundle: RiftLocale.bundle)
            case .showStatus: String(localized: "Show Status", bundle: RiftLocale.bundle)
            case .reviewWaiting: String(localized: "Review", bundle: RiftLocale.bundle)
            case .resumeRules: String(localized: "Resume Rules", bundle: RiftLocale.bundle)
            }
        }
    }

    public let state: State
    public let title: String
    public let detail: String
    public let tone: Tone
    public let traffic: Traffic
    public let action: Action?
    public let symbolName: String
    /// What macOS says about the filter.
    public private(set) var filter: FilterStatus = .unknown

    /// Whether every page should show this state, because something is wrong
    /// or the person's rules aren't being used.
    public var showsBanner: Bool {
        switch state {
        case .active(.filterOff): true
        case .preview, .checking, .settingUp, .connecting, .waiting, .active: false
        default: true
        }
    }

    /// Every saved change is in this state until the filter confirms it, which
    /// takes a moment. It's only a problem when it lasts.
    public var isUsuallyBrief: Bool { state == .rulesNotCurrent }

    /// Whether connections can appear at all. An empty list means something
    /// different when the filter isn't there to see them.
    public var canShowActivity: Bool {
        switch state {
        case .preview, .active, .waiting, .connecting, .rulesAtRisk, .rulesNotCurrent,
             .allowingEverything, .modeUnknown, .filterSilent:
            true
        default:
            false
        }
    }

    /// The rules in a few words, for a row beside the filter's own state.
    public var rulesSummary: String {
        switch state {
        case .active(.filterOff): String(localized: "Paused", bundle: RiftLocale.bundle)
        case .active, .waiting, .rulesAtRisk: String(localized: "In effect", bundle: RiftLocale.bundle)
        case .rulesNotCurrent: String(localized: "Previous rules in effect", bundle: RiftLocale.bundle)
        case .setupNeeded, .needsApproval, .filterTurnedOff, .allowingEverything:
            String(localized: "Not in effect", bundle: RiftLocale.bundle)
        case .configurationUnreadable: String(localized: "Can’t be read", bundle: RiftLocale.bundle)
        default: String(localized: "Not confirmed", bundle: RiftLocale.bundle)
        }
    }

    /// How many rules there are, only while they're in effect. In any other
    /// state a count would read as if the rules applied.
    public func rulesDetail(ruleCount: Int?, blocklistCount: Int?) -> String {
        guard rulesApply, let ruleCount, let blocklistCount else { return rulesSummary }
        if ruleCount == 0, blocklistCount == 0 {
            return String(localized: "No rules", bundle: RiftLocale.bundle)
        }
        let rules = String(localized: "\(ruleCount) rules", bundle: RiftLocale.bundle)
        guard blocklistCount > 0 else { return rules }
        let lists = String(localized: "\(blocklistCount) blocklists", bundle: RiftLocale.bundle)
        return "\(rules), \(lists)"
    }

    private var rulesApply: Bool {
        switch state {
        case .active(.filterOff): false
        case .active, .waiting, .rulesAtRisk: true
        default: false
        }
    }

    public static func resolve(_ input: ProtectionInputs) -> ProtectionStatus {
        var status = resolveState(input)
        status.filter = FilterStatus(input)
        return status
    }

    /// What Rift does with a connection no rule decides in `mode`, whatever
    /// is waiting.
    public static func title(for mode: OperationMode) -> String { active(mode, blocksUnanswered: false).title }

    private static func resolveState(_ input: ProtectionInputs) -> ProtectionStatus {
        if input.isPreview { return preview }
        if !input.buildCanFilter { return cannotFilter }
        guard let lifecycle = input.lifecycle else { return checking }
        if input.configurationUnreadable { return unreadable(hasActivePolicy: input.hasActivePolicy) }
        switch lifecycle {
        case .notInstalled: return setupNeeded
        case .activating, .active, .savingFilterConfiguration, .stale, .replacing, .uninstalling:
            return settingUp(title: input.lifecycleTitle)
        case .awaitingApproval: return needsApproval
        case .disabled: return input.isOffInSystemSettings ? filterOffInSystemSettings : filterTurnedOff
        case .denied(let message): return lifecycleProblem(message, action: .openSystemSettings)
        case .failed(let message): return lifecycleProblem(message, action: .showStatus)
        case .enabled: return resolveEnabled(input)
        }
    }

    private static func resolveEnabled(_ input: ProtectionInputs) -> ProtectionStatus {
        switch input.controller {
        case .starting, .connected(.starting): return connecting
        case .unreachable, .failed: return unreachable
        case .connected(.degradedNoPolicy): return allowingEverything
        case .connected(.degradedPersistence):
            return input.hasActivePolicy ? rulesAtRisk : allowingEverything
        case .connected(.unavailable):
            return input.hasActivePolicy ? unreachable : allowingEverything
        case .connected(.ready): break
        }
        guard input.desiredKnown else { return connecting }
        guard input.hasActivePolicy else { return allowingEverything }
        guard input.rulesMatchDesired else { return rulesNotCurrent }
        guard input.filterServiceConfirmed else { return connecting }
        guard let mode = input.mode, mode != .degradedFallback else { return modeUnknown }
        if input.filterSilent, mode != .filterOff { return filterSilent }
        if input.waitingPrompts > 0 {
            return waiting(input.waitingPrompts, blocked: input.unansweredBlocked)
        }
        return active(mode, blocksUnanswered: input.blocksUnanswered)
    }

    private static var filterSilent: ProtectionStatus {
        ProtectionStatus(
            state: .filterSilent,
            title: String(localized: "No connections are reaching Rift", bundle: RiftLocale.bundle),
            detail: String(localized: "The filter is on, but nothing has reached Rift for more than \(Int(FilterLiveness.silenceThreshold / 60)) minutes, so your rules may not be in effect. If this continues, restart your Mac.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .unknown, action: .showStatus, symbolName: "exclamationmark.shield"
        )
    }

    private static var preview: ProtectionStatus {
        ProtectionStatus(
            state: .preview,
            title: String(localized: "Preview", bundle: RiftLocale.bundle),
            detail: String(localized: "This is sample data. Nothing on this Mac changes.", bundle: RiftLocale.bundle),
            tone: .preview, traffic: .unknown, action: nil, symbolName: "eye"
        )
    }

    private static var cannotFilter: ProtectionStatus {
        ProtectionStatus(
            state: .cannotFilter,
            title: String(localized: "This copy of Rift can’t filter", bundle: RiftLocale.bundle),
            detail: String(localized: "To filter connections, install a signed copy of Rift.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .unknown, action: .showStatus, symbolName: "shield.slash"
        )
    }

    private static var checking: ProtectionStatus {
        ProtectionStatus(
            state: .checking,
            title: String(localized: "Checking the filter", bundle: RiftLocale.bundle),
            detail: String(localized: "Rift is waiting for macOS to report the filter’s status.", bundle: RiftLocale.bundle),
            tone: .neutral, traffic: .unknown, action: nil, symbolName: "shield.slash"
        )
    }

    private static func unreadable(hasActivePolicy: Bool) -> ProtectionStatus {
        ProtectionStatus(
            state: .configurationUnreadable,
            title: String(localized: "Rift can’t read your rules", bundle: RiftLocale.bundle),
            detail: hasActivePolicy
                ? String(localized: "The filter is using your last working rules. To change them, restore a backup.", bundle: RiftLocale.bundle)
                : String(localized: "Rift can’t confirm that any rules are in effect. Restore a backup.", bundle: RiftLocale.bundle),
            tone: .attention,
            traffic: hasActivePolicy ? .rulesApply : .unknown,
            action: .showStatus,
            symbolName: "exclamationmark.shield"
        )
    }

    private static var setupNeeded: ProtectionStatus {
        ProtectionStatus(
            state: .setupNeeded,
            title: String(localized: "The filter isn’t installed", bundle: RiftLocale.bundle),
            detail: String(localized: "All connections are allowed until you install it.", bundle: RiftLocale.bundle),
            tone: .neutral, traffic: .allAllowed, action: .setUp, symbolName: "shield.slash"
        )
    }

    private static func settingUp(title: String?) -> ProtectionStatus {
        ProtectionStatus(
            state: .settingUp,
            title: title ?? String(localized: "Updating the filter", bundle: RiftLocale.bundle),
            detail: String(localized: "Rift can’t confirm that your rules are in effect until this finishes.", bundle: RiftLocale.bundle),
            tone: .neutral, traffic: .unknown, action: nil, symbolName: "shield.slash"
        )
    }

    private static var needsApproval: ProtectionStatus {
        ProtectionStatus(
            state: .needsApproval,
            title: String(localized: "The filter needs your approval", bundle: RiftLocale.bundle),
            detail: String(localized: "All connections are allowed until you turn on Rift in System Settings › General › Login Items & Extensions › Network Extensions.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .allAllowed, action: .openSystemSettings,
            symbolName: "exclamationmark.shield"
        )
    }

    private static var filterTurnedOff: ProtectionStatus {
        ProtectionStatus(
            state: .filterTurnedOff,
            title: String(localized: "The filter is off", bundle: RiftLocale.bundle),
            detail: String(localized: "All connections are allowed until you turn it on.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .allAllowed, action: .turnOnFilter, symbolName: "shield.slash"
        )
    }

    private static var filterOffInSystemSettings: ProtectionStatus {
        ProtectionStatus(
            state: .filterTurnedOff,
            title: String(localized: "The filter is off in System Settings", bundle: RiftLocale.bundle),
            detail: String(localized: "All connections are allowed until you turn on Rift in System Settings › General › Login Items & Extensions › Network Extensions.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .allAllowed, action: .openSystemSettings, symbolName: "shield.slash"
        )
    }

    private static func lifecycleProblem(_ message: String, action: Action) -> ProtectionStatus {
        // The filter's own messages say when connections aren't filtered.
        let statesEffect = message.contains(String(
            localized: "aren’t being filtered", bundle: RiftLocale.bundle,
            comment: "Must appear word for word in the filter messages that say connections aren’t being filtered"
        ))
        return ProtectionStatus(
            state: .lifecycleProblem,
            title: String(localized: "The filter has a problem", bundle: RiftLocale.bundle),
            detail: statesEffect
                ? message
                : String(localized: "\(message) Rift can’t confirm that connections are being filtered.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .unknown, action: action,
            symbolName: "exclamationmark.shield"
        )
    }

    private static var connecting: ProtectionStatus {
        ProtectionStatus(
            state: .connecting,
            title: String(localized: "Connecting to the filter", bundle: RiftLocale.bundle),
            detail: String(localized: "Rift can’t confirm yet that your rules are in effect.", bundle: RiftLocale.bundle),
            tone: .neutral, traffic: .unknown, action: nil, symbolName: "shield.slash"
        )
    }

    private static var unreachable: ProtectionStatus {
        ProtectionStatus(
            state: .unreachable,
            title: String(localized: "Rift can’t reach the filter", bundle: RiftLocale.bundle),
            detail: String(localized: "Rift can’t confirm that your rules are in effect, and it can’t ask about new connections.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .unknown, action: .tryAgain,
            symbolName: "exclamationmark.shield"
        )
    }

    private static var modeUnknown: ProtectionStatus {
        ProtectionStatus(
            state: .modeUnknown,
            title: String(localized: "Rift can’t confirm the mode", bundle: RiftLocale.bundle),
            detail: String(localized: "New connections may be allowed or blocked. Choose a mode again.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .unknown, action: .showStatus,
            symbolName: "exclamationmark.shield"
        )
    }

    private static var allowingEverything: ProtectionStatus {
        ProtectionStatus(
            state: .allowingEverything,
            title: String(localized: "The filter has no rules", bundle: RiftLocale.bundle),
            detail: String(localized: "All connections are allowed because the filter hasn’t loaded your rules.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .allAllowed, action: .tryAgain,
            symbolName: "exclamationmark.shield"
        )
    }

    private static var rulesAtRisk: ProtectionStatus {
        ProtectionStatus(
            state: .rulesAtRisk,
            title: String(localized: "The filter can’t save its state", bundle: RiftLocale.bundle),
            detail: String(localized: "Your rules are in effect, but temporary rules may not apply.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .rulesApply, action: .showStatus,
            symbolName: "exclamationmark.shield"
        )
    }

    private static var rulesNotCurrent: ProtectionStatus {
        ProtectionStatus(
            state: .rulesNotCurrent,
            title: String(localized: "Your latest rules aren’t in effect", bundle: RiftLocale.bundle),
            detail: String(localized: "The filter is using your previous rules. Your changes are saved.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .rulesApply, action: .tryAgain,
            symbolName: "exclamationmark.shield"
        )
    }

    private static func waiting(_ count: Int, blocked: Bool) -> ProtectionStatus {
        ProtectionStatus(
            state: .waiting(count),
            title: count == 1
                ? String(localized: "1 connection is waiting", bundle: RiftLocale.bundle)
                : String(localized: "\(count) connections are waiting", bundle: RiftLocale.bundle),
            detail: blocked
                ? String(localized: "Connections you don’t answer in time are blocked.", bundle: RiftLocale.bundle)
                : String(localized: "Connections you don’t answer in time are allowed.", bundle: RiftLocale.bundle),
            tone: .attention, traffic: .rulesApply, action: .reviewWaiting,
            symbolName: "exclamationmark.shield"
        )
    }

    private static func active(_ mode: OperationMode, blocksUnanswered: Bool) -> ProtectionStatus {
        switch mode {
        case .alert:
            ProtectionStatus(
                state: .active(mode), title: String(localized: "Asking about connections with no rule", bundle: RiftLocale.bundle),
                detail: blocksUnanswered
                    ? String(localized: "If you don’t answer in time, the connection is blocked.", bundle: RiftLocale.bundle)
                    : String(localized: "If you don’t answer in time, the connection is allowed.", bundle: RiftLocale.bundle),
                tone: .good, traffic: .rulesApply, action: nil, symbolName: "questionmark.circle"
            )
        case .silentAllow:
            ProtectionStatus(
                state: .active(mode), title: String(localized: "Allowing connections with no rule", bundle: RiftLocale.bundle),
                detail: String(localized: "Connections are allowed unless a rule blocks them.", bundle: RiftLocale.bundle),
                tone: .neutral, traffic: .rulesApply, action: nil, symbolName: "eye"
            )
        case .silentDeny:
            ProtectionStatus(
                state: .active(mode), title: String(localized: "Blocking connections with no rule", bundle: RiftLocale.bundle),
                detail: String(localized: "Connections are blocked unless a rule allows them.", bundle: RiftLocale.bundle),
                tone: .good, traffic: .rulesApply, action: nil, symbolName: "xmark.shield"
            )
        case .filterOff:
            ProtectionStatus(
                state: .active(mode), title: String(localized: "Rules are paused", bundle: RiftLocale.bundle),
                detail: String(localized: "All connections are allowed.", bundle: RiftLocale.bundle),
                tone: .neutral, traffic: .allAllowed, action: .resumeRules, symbolName: "pause.circle"
            )
        case .degradedFallback:
            modeUnknown
        }
    }
}
