import RiftCore
import Foundation

public struct BlocklistEntryImpact: Sendable, Hashable {
    public let entry: BlocklistEntry
    public let sourceNames: [String]
    public let activeSourceNames: [String]
    public let isDisabled: Bool

    public init(
        entry: BlocklistEntry,
        sourceNames: [String],
        activeSourceNames: [String],
        isDisabled: Bool
    ) {
        self.entry = entry
        self.sourceNames = sourceNames
        self.activeSourceNames = activeSourceNames
        self.isDisabled = isDisabled
    }

    /// Whether the entry is on, and in a blocklist that's on.
    public var isBlocking: Bool { !isDisabled && !activeSourceNames.isEmpty }

    /// What Settings says about a server that was looked up: which blocklists
    /// block it, or that none do and why. Names only what blocks it now.
    /// - Parameter others: the other entries that cover the same server.
    public func summary(others: [BlocklistEntryImpact]) -> String {
        let blocking = others.filter(\.isBlocking).map(\.entry.description)
        if isBlocking {
            let blocked = String(localized: "Blocked by \(Self.list(activeSourceNames)).", bundle: .module)
            guard !blocking.isEmpty else { return blocked }
            return blocked + " " + String(localized: "Also blocked by blocklist entries for \(Self.list(blocking)).", bundle: .module)
        }
        let reason = isDisabled
            ? String(localized: "This entry is off.", bundle: .module)
            : String(localized: "This entry is only in blocklists that are off: \(Self.list(sourceNames)).", bundle: .module)
        let effect = blocking.isEmpty
            ? String(localized: "Your blocklists don’t block this server.", bundle: .module)
            : String(localized: "Still blocked by blocklist entries for \(Self.list(blocking)).", bundle: .module)
        return "\(effect) \(reason)"
    }

    /// The first three names, and how many more there are.
    private static func list(_ names: [String]) -> String {
        let shown = names.prefix(3).map { DisplaySanitizer.plainText($0) }.joined(separator: ", ")
        return names.count > 3 ? String(localized: "\(shown) and \(names.count - 3) more", bundle: .module) : shown
    }
}

public enum BlocklistEntryOverrideError: Error, Sendable, Equatable {
    case requiresSingleEntry
    case unknownEntry
    case tooManyDisabledEntries
    case invalidManagedRule
    case unchanged
}

public enum BlocklistEntryOverrides {
    public static let maximumDisabledEntries = 10_000

    public static func parseSingle(_ value: String) throws -> BlocklistEntry {
        let entries = try BlocklistParser.parse(Data(value.utf8))
        guard entries.count == 1, let entry = entries.first else {
            throw BlocklistEntryOverrideError.requiresSingleEntry
        }
        return entry
    }

    public static func impact(
        for entry: BlocklistEntry,
        configuration: PolicyConfigurationDraft
    ) throws -> BlocklistEntryImpact {
        let sourceIDs = try membershipSourceIDs(for: entry, rules: configuration.rules)
        guard !sourceIDs.isEmpty else { throw BlocklistEntryOverrideError.unknownEntry }
        let sources = configuration.blocklists.filter { sourceIDs.contains($0.id) }
        let sorter: (BlocklistSource, BlocklistSource) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return BlocklistEntryImpact(
            entry: entry,
            sourceNames: sources.sorted(by: sorter).map(\.name),
            activeSourceNames: sources.filter { $0.status == .active }.sorted(by: sorter).map(\.name),
            isDisabled: configuration.disabledBlocklistEntries.contains(entry)
        )
    }

    /// The entries that block what was typed, most specific first: for a
    /// name, the exact entry and every entry covering it with its subdomains;
    /// for an address or range, every entry whose range covers all of it.
    public static func coveringEntries(
        for value: String,
        configuration: PolicyConfigurationDraft
    ) throws -> [BlocklistEntryImpact] {
        let typed = try parseSingle(value)
        let known = try allEntries(in: configuration.rules)
            .union(configuration.disabledBlocklistEntries)
        let matches: [BlocklistEntry]
        if let name = typed.name {
            matches = known.filter { $0.covers(name) }.sorted { lhs, rhs in
                let left = lhs.name?.labelCount ?? 0
                let right = rhs.name?.labelCount ?? 0
                if left != right { return left > right }
                return lhs < rhs
            }
        } else if case .address(let typedRange) = typed {
            matches = known.filter { entry in
                guard case .address(let range) = entry else { return false }
                return range.contains(typedRange.lowerBound) && range.contains(typedRange.upperBound)
            }.sorted { lhs, rhs in
                guard case .address(let left) = lhs, case .address(let right) = rhs else { return lhs < rhs }
                // Every match covers the typed range, so the one starting
                // later, or ending sooner, is the narrower one.
                if left.lowerBound != right.lowerBound { return left.lowerBound > right.lowerBound }
                return left.upperBound < right.upperBound
            }
        } else {
            matches = []
        }
        return try matches.compactMap { entry in
            try? impact(for: entry, configuration: configuration)
        }
    }

    public static func retainingKnownEntries(
        _ disabled: Set<BlocklistEntry>,
        in rules: [Rule]
    ) throws -> Set<BlocklistEntry> {
        disabled.intersection(try allEntries(in: rules))
    }

    static func allEntries(in rules: [Rule]) throws -> Set<BlocklistEntry> {
        var result: Set<BlocklistEntry> = []
        for rule in rules where rule.blocklistSourceID != nil {
            guard let entries = entries(in: rule) else {
                throw BlocklistEntryOverrideError.invalidManagedRule
            }
            result.formUnion(entries)
        }
        return result
    }

    static func membershipSourceIDs(
        for entry: BlocklistEntry,
        rules: [Rule]
    ) throws -> Set<UUID> {
        var result: Set<UUID> = []
        for rule in rules {
            guard let sourceID = rule.blocklistSourceID else { continue }
            guard let entries = entries(in: rule) else {
                throw BlocklistEntryOverrideError.invalidManagedRule
            }
            if entries.contains(entry) { result.insert(sourceID) }
        }
        return result
    }

    static func entries(in rule: Rule) -> [BlocklistEntry]? {
        switch rule.destination {
        case .exactHostnameSet(let values): values.map(BlocklistEntry.domain)
        case .domainSet(let values): values.map(BlocklistEntry.domainAndSubdomains)
        case .ipSet(let values): values.map(BlocklistEntry.address)
        case .endpointClass, .anyEndpoint: nil
        }
    }
}

enum BlocklistPolicyCompiler {
    static func effectiveRules(for draft: PolicyConfigurationDraft) throws -> [Rule] {
        var result = draft.rules.filter { $0.blocklistSourceID == nil }
        var emittedEntries: Set<BlocklistEntry> = []
        let activeSourceIDs = Set(draft.blocklists.lazy
            .filter { $0.status == .active }
            .map(\.id))
        let managed = draft.rules.filter { $0.blocklistSourceID != nil }.sorted {
            let leftSource = $0.blocklistSourceID?.uuidString ?? ""
            let rightSource = $1.blocklistSourceID?.uuidString ?? ""
            return leftSource == rightSource
                ? $0.id.uuidString < $1.id.uuidString
                : leftSource < rightSource
        }
        for rule in managed {
            guard let sourceID = rule.blocklistSourceID,
                  activeSourceIDs.contains(sourceID) else { continue }
            guard let entries = BlocklistEntryOverrides.entries(in: rule) else {
                throw BlocklistEntryOverrideError.invalidManagedRule
            }
            let retained = entries.filter {
                !draft.disabledBlocklistEntries.contains($0)
                    && emittedEntries.insert($0).inserted
            }
            guard !retained.isEmpty else { continue }
            result.append(try rule.replacingBlocklistEntries(retained))
        }
        return result
    }
}

private extension Rule {
    var blocklistSourceID: UUID? {
        guard case .blocklist(let sourceID) = source else { return nil }
        return sourceID
    }

    func replacingBlocklistEntries(_ entries: [BlocklistEntry]) throws -> Rule {
        let destination: DestinationCondition
        switch entries.first {
        case .domain:
            let values = entries.compactMap { entry -> DomainName? in
                guard case .domain(let value) = entry else { return nil }
                return value
            }
            guard values.count == entries.count else {
                throw BlocklistEntryOverrideError.invalidManagedRule
            }
            destination = try .normalizedExactHostnameSet(values)
        case .domainAndSubdomains:
            let values = entries.compactMap { entry -> DomainName? in
                guard case .domainAndSubdomains(let value) = entry else { return nil }
                return value
            }
            guard values.count == entries.count else {
                throw BlocklistEntryOverrideError.invalidManagedRule
            }
            destination = try .normalizedDomainSet(values)
        case .address:
            let values = entries.compactMap { entry -> IPInterval? in
                guard case .address(let value) = entry else { return nil }
                return value
            }
            guard values.count == entries.count else {
                throw BlocklistEntryOverrideError.invalidManagedRule
            }
            destination = try .normalizedIPSet(values)
        case nil:
            throw BlocklistEntryOverrideError.invalidManagedRule
        }
        return try Rule(
            id: id, lineageID: lineageID, revision: revision,
            action: action, priority: priority, process: process,
            destination: destination, transportProtocol: transportProtocol,
            port: port, direction: direction, owner: owner,
            profileID: profileID, localGroupID: localGroupID,
            expiresAt: expiresAt, isEnabled: isEnabled, flags: flags,
            reviewState: reviewState, source: source, notes: notes,
            createdAt: createdAt, modifiedAt: modifiedAt
        )
    }
}
