import Foundation

// The words shown for each filter, sort and range. The raw values stay in
// English, because they identify the choice wherever it's kept.

extension MonitorDecisionFilter {
    public var title: String {
        switch self {
        case .all: String(localized: "All decisions", bundle: .module)
        case .allowed: String(localized: "Allowed", bundle: .module)
        case .denied: String(localized: "Blocked", bundle: .module)
        case .unresolved: String(localized: "No rule applied", bundle: .module)
        }
    }
}

extension MonitorDirectionFilter {
    public var title: String {
        switch self {
        case .all: String(localized: "All directions", bundle: .module)
        case .incoming: String(localized: "Incoming", bundle: .module)
        case .outgoing: String(localized: "Outgoing", bundle: .module)
        }
    }
}

extension MonitorLocalityFilter {
    public var title: String {
        switch self {
        case .all: String(localized: "All networks", bundle: .module)
        case .internet: String(localized: "Internet", bundle: .module)
        case .local: String(localized: "Local network", bundle: .module)
        }
    }
}

extension MonitorOwnerFilter {
    public var title: String {
        switch self {
        case .all: String(localized: "All owners", bundle: .module)
        case .user: String(localized: "Your apps", bundle: .module)
        case .system: String(localized: "System services", bundle: .module)
        case .unknown: String(localized: "Unknown owner", bundle: .module)
        }
    }
}

extension MonitorTimeFilter {
    public var title: String {
        switch self {
        case .twoMinutes: String(localized: "2 minutes", bundle: .module)
        case .tenMinutes: String(localized: "10 minutes", bundle: .module)
        case .all: String(localized: "All history", bundle: .module)
        case .hour: String(localized: "This Hour", bundle: .module)
        case .fiveHours: String(localized: "5 hours", bundle: .module)
        case .day: String(localized: "Today", bundle: .module)
        case .threeDays: String(localized: "3 days", bundle: .module)
        case .week: String(localized: "This Week", bundle: .module)
        case .month: String(localized: "This Month", bundle: .module)
        case .thirtyDays: String(localized: "30 days", bundle: .module)
        }
    }
}
