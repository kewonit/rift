import Foundation
import RiftCore

/// What macOS says about the filter, in a word or two. "On" means macOS has
/// it turned on, not that the person's rules are in effect.
public enum FilterStatus: Sendable, Equatable {
    case unavailable
    case checking
    case notInstalled
    case needsApproval
    case changing
    case off
    case on
    case unknown

    init(_ input: ProtectionInputs) {
        guard input.buildCanFilter else { self = .unavailable; return }
        self = switch input.lifecycle {
        case nil: input.isPreview ? .unknown : .checking
        case .notInstalled: .notInstalled
        case .awaitingApproval: .needsApproval
        case .activating, .active, .savingFilterConfiguration, .stale, .replacing, .uninstalling: .changing
        case .disabled: .off
        case .enabled: .on
        case .denied, .failed: .unknown
        }
    }

    public var title: String {
        switch self {
        case .unavailable: String(localized: "Not available", bundle: .module)
        case .checking: String(localized: "Checking…", bundle: .module)
        case .notInstalled: String(localized: "Not installed", bundle: .module)
        case .needsApproval: String(localized: "Waiting for approval", bundle: .module)
        case .changing: String(localized: "Updating…", bundle: .module)
        case .off: String(localized: "Off", bundle: .module)
        case .on: String(localized: "On", bundle: .module)
        case .unknown: String(localized: "Not confirmed", bundle: .module)
        }
    }

    /// Whether there's an installed filter that the mode and rules can apply to.
    public var isInstalled: Bool {
        switch self {
        case .off, .on, .unknown: true
        case .unavailable, .checking, .notInstalled, .needsApproval, .changing: false
        }
    }
}

/// When a connection last reached Rift, for Status.
public enum LastConnectionSeen {
    /// - Parameter isRecording: whether connections reach Rift at all right
    ///   now. With history off and no activity view open they don't, so an old
    ///   time would look like a filter that stopped.
    public static func text(at date: Date?, now: Date, isRecording: Bool, locale: Locale = .current) -> String {
        guard isRecording else { return String(localized: "Not recorded while history is off", bundle: .module) }
        guard let date else { return String(localized: "None yet", bundle: .module) }
        guard now.timeIntervalSince(date) >= 1 else { return String(localized: "Just now", bundle: .module) }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
