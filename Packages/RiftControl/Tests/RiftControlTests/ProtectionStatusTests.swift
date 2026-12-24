import AppKit
import RiftControl
import RiftCore
import RiftIPC
import Testing

private func healthy(
    mode: OperationMode? = .silentAllow,
    readiness: ProviderReadiness = .ready,
    waiting: Int = 0
) -> ProtectionInputs {
    ProtectionInputs(
        lifecycle: .enabled,
        controller: .connected(readiness),
        filterServiceConfirmed: readiness == .ready,
        hasActivePolicy: true,
        desiredKnown: true,
        rulesMatchDesired: true,
        mode: mode,
        waitingPrompts: waiting
    )
}

/// One input for every state the status can report.
private let everyState: [(ProtectionStatus.State, ProtectionInputs)] = {
    var cases: [(ProtectionStatus.State, ProtectionInputs)] = [
        (.preview, ProtectionInputs(isPreview: true)),
        (.cannotFilter, ProtectionInputs(buildCanFilter: false, lifecycle: .notInstalled)),
        (.checking, ProtectionInputs()),
        (.configurationUnreadable, ProtectionInputs(lifecycle: .enabled, configurationUnreadable: true)),
        (.setupNeeded, ProtectionInputs(lifecycle: .notInstalled)),
        (.settingUp, ProtectionInputs(lifecycle: .activating, lifecycleTitle: "Installing…")),
        (.settingUp, ProtectionInputs(lifecycle: .uninstalling)),
        (.needsApproval, ProtectionInputs(lifecycle: .awaitingApproval)),
        (.filterTurnedOff, ProtectionInputs(lifecycle: .disabled)),
        (.filterTurnedOff, ProtectionInputs(lifecycle: .disabled, isOffInSystemSettings: true)),
        (.lifecycleProblem, ProtectionInputs(lifecycle: .failed(message: "It failed."))),
        (.lifecycleProblem, ProtectionInputs(lifecycle: .denied(message: "It was denied."))),
        (.connecting, ProtectionInputs(lifecycle: .enabled, controller: .starting)),
        (.connecting, ProtectionInputs(lifecycle: .enabled, controller: .connected(.starting))),
        (.unreachable, ProtectionInputs(lifecycle: .enabled, controller: .unreachable)),
        (.unreachable, ProtectionInputs(lifecycle: .enabled, controller: .failed)),
        (.allowingEverything, ProtectionInputs(lifecycle: .enabled, controller: .connected(.degradedNoPolicy))),
        (.waiting(2), healthy(waiting: 2)),
    ]
    var atRisk = healthy(readiness: .degradedPersistence)
    atRisk.hasActivePolicy = true
    cases.append((.rulesAtRisk, atRisk))
    var notCurrent = healthy()
    notCurrent.rulesMatchDesired = false
    notCurrent.filterServiceConfirmed = false
    cases.append((.rulesNotCurrent, notCurrent))
    cases.append((.modeUnknown, healthy(mode: nil)))
    cases.append((.modeUnknown, healthy(mode: .degradedFallback)))
    for mode: OperationMode in [.alert, .silentAllow, .silentDeny, .filterOff] {
        cases.append((.active(mode), healthy(mode: mode)))
    }
    return cases
}()

@Test func everyInputResolvesToItsExpectedState() {
    for (state, input) in everyState {
        #expect(ProtectionStatus.resolve(input).state == state)
    }
}

@Test func greenMeansSomethingCanActuallyBeBlocked() {
    for (state, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        let canBlockByDefault = state == .active(.alert) || state == .active(.silentDeny)
        #expect((status.tone == .good) == canBlockByDefault)
    }
}

@Test func noStatusClaimsProtection() {
    for (_, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        #expect(!status.title.lowercased().contains("protect"))
        #expect(!status.detail.lowercased().contains("protect"))
    }
}

@Test func allConnectionsIsOnlySaidWhenThatsTrue() {
    for (_, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        let text = (status.title + " " + status.detail).lowercased()
        if text.contains("all connections") { #expect(status.traffic == .allAllowed) }
    }
}

@Test func everyProblemOffersAWayForward() {
    for (_, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        if status.tone == .attention { #expect(status.action != nil) }
    }
}

@Test func theDefaultInstallDoesNotClaimToBlock() {
    let status = ProtectionStatus.resolve(healthy(mode: .silentAllow))
    #expect(status.title == "Allowing connections with no rule")
    #expect(status.tone == .neutral)
}

@Test func pausedRulesAreNotPresentedAsWorking() {
    let status = ProtectionStatus.resolve(healthy(mode: .filterOff))
    #expect(status.tone == .neutral)
    #expect(status.traffic == .allAllowed)
    #expect(status.rulesSummary == "Paused")
}

@Test func persistenceFailureWithoutAPolicyAllowsEverything() {
    var input = healthy(readiness: .degradedPersistence)
    input.hasActivePolicy = false
    #expect(ProtectionStatus.resolve(input).state == .allowingEverything)
}

@Test func anUnavailableProviderDependsOnWhetherAPolicyIsLoaded() {
    var input = healthy(readiness: .unavailable)
    #expect(ProtectionStatus.resolve(input).state == .unreachable)
    input.hasActivePolicy = false
    #expect(ProtectionStatus.resolve(input).state == .allowingEverything)
}

@Test func anUnreadableConfigurationSaysWhetherOldRulesStillApply() {
    let kept = ProtectionStatus.resolve(ProtectionInputs(
        lifecycle: .enabled, hasActivePolicy: true, configurationUnreadable: true
    ))
    #expect(kept.traffic == .rulesApply)
    #expect(kept.detail.contains("last working rules"))
    let lost = ProtectionStatus.resolve(ProtectionInputs(
        lifecycle: .enabled, configurationUnreadable: true
    ))
    #expect(lost.traffic == .unknown)
}

@Test func aFailureThatAlreadyStatesTheEffectIsNotRepeated() {
    let message = "macOS couldn’t turn on the filter, so connections aren’t being filtered."
    let status = ProtectionStatus.resolve(ProtectionInputs(lifecycle: .failed(message: message)))
    #expect(status.detail == message)
}

@Test func everyPageShowsProblemsAndPausedRulesAndNothingElse() {
    #expect(ProtectionStatus.resolve(ProtectionInputs(lifecycle: .notInstalled)).showsBanner)
    #expect(ProtectionStatus.resolve(ProtectionInputs(lifecycle: .disabled)).showsBanner)
    #expect(!ProtectionStatus.resolve(healthy()).showsBanner)
    #expect(!ProtectionStatus.resolve(healthy(waiting: 1)).showsBanner)
    #expect(ProtectionStatus.resolve(healthy(mode: .filterOff)).showsBanner)
    #expect(!ProtectionStatus.resolve(ProtectionInputs(isPreview: true)).showsBanner)
}

@Test func everyStatusSymbolExists() {
    for (_, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        #expect(NSImage(systemSymbolName: status.symbolName, accessibilityDescription: nil) != nil)
        if status.tone != .preview {
            #expect(NSImage(systemSymbolName: "\(status.symbolName).fill", accessibilityDescription: nil) != nil)
        }
    }
}

/// Status shows only the title while nothing is wrong, and `riftctl status`
/// prints both, so neither can depend on the other or on Rift's own pages.
@Test func everyTitleIsShortAndEveryDetailIsWholeSentences() {
    for (state, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        #expect(status.title.count <= 45, "\(state)")
        #expect(!status.title.hasSuffix("."))
        #expect(status.detail.hasSuffix("."), "\(state)")
        #expect(!status.detail.contains(status.title))
    }
}

@Test func rulesAreCalledInEffectOnlyWhenThatIsConfirmed() {
    for (state, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        let confirmed = switch state {
        case .active(.filterOff): false
        case .active, .waiting, .rulesAtRisk: true
        default: false
        }
        #expect((status.rulesSummary == "In effect") == confirmed, "\(state)")
        #expect((status.rulesDetail(ruleCount: 42, blocklistCount: 2) == "42 rules, 2 blocklists") == confirmed, "\(state)")
    }
}

@Test func aProblemThatSaysConnectionsAreAllowedSaysSoInItsDetail() {
    for (state, input) in everyState where state != .preview {
        let status = ProtectionStatus.resolve(input)
        guard status.traffic == .allAllowed else { continue }
        #expect(status.detail.contains("All connections are allowed"), "\(state)")
    }
}

/// Another copy of Rift may be filtering, and this one can't tell.
@Test func aCopyThatCannotFilterClaimsNothingAboutConnections() {
    let status = ProtectionStatus.resolve(ProtectionInputs(buildCanFilter: false))
    #expect(status.traffic == .unknown)
    #expect(!status.detail.contains("allowed"))
    #expect(status.rulesSummary == "Not confirmed")
}

@Test func askingSaysWhatHappensToAnUnansweredConnection() {
    var input = healthy(mode: .alert)
    #expect(ProtectionStatus.resolve(input).detail.contains("is allowed"))
    input.blocksUnanswered = true
    #expect(ProtectionStatus.resolve(input).detail.contains("is blocked"))
}

/// `riftctl status` can show the title alone, so it has to leave room for
/// the rules.
@Test func everyModeTitleIsAboutConnectionsWithoutARule() {
    for mode: OperationMode in [.alert, .silentAllow, .silentDeny] {
        let title = ProtectionStatus.resolve(healthy(mode: mode)).title
        #expect(title.contains("connections with no rule"))
        #expect(title == ProtectionStatus.title(for: mode))
    }
}

/// Rift can't switch the filter back on where macOS switched it off.
@Test func whatOnlySystemSettingsCanFixOpensSystemSettings() {
    for input in [
        ProtectionInputs(lifecycle: .awaitingApproval),
        ProtectionInputs(lifecycle: .denied(message: "No.")),
        ProtectionInputs(lifecycle: .disabled, isOffInSystemSettings: true),
    ] {
        #expect(ProtectionStatus.resolve(input).action == .openSystemSettings)
    }
    #expect(ProtectionStatus.resolve(ProtectionInputs(lifecycle: .disabled)).action == .turnOnFilter)
}

@Test func onlyChangesWaitingForTheFilterAreUsuallyBrief() {
    var changing = healthy()
    changing.rulesMatchDesired = false
    let status = ProtectionStatus.resolve(changing)
    #expect(status.state == .rulesNotCurrent && status.isUsuallyBrief && status.showsBanner)
    for (_, input) in everyState {
        let status = ProtectionStatus.resolve(input)
        #expect(status.isUsuallyBrief == (status.state == .rulesNotCurrent))
    }
}
