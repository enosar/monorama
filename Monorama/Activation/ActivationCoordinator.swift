import Foundation

/// Owns every change to display layout and monitor inputs.
///
/// Activations are serialized. A failed activation stops forward progress and
/// attempts to restore the state captured before it began, reporting honestly
/// when restoration could not be verified.
final class ActivationCoordinator {
    private struct PendingInput {
        var targetID: UUID
        var liveID: UInt32
        var displayName: String
        var identity: DisplayIdentity
        var desired: MonitorInput
        var prior: MonitorInput?
    }

    private struct Failure: Error {
        var issue: ActivationIssue
    }

    private let displays: DisplayServicing
    private let inputs: MonitorInputServicing
    private let clock: () -> Date

    var settings: CoordinatorSettings
    /// Delay allowed for the window server to settle after a layout write.
    var settleDelay: TimeInterval
    /// Pause between the layout and input phases so the monitor can catch up
    /// before its input is switched (or after, when inputs run first).
    var postPhaseDelay: TimeInterval
    /// Time allowed for a monitor to come back after a DDC power-on request.
    var wakeDelay: TimeInterval
    private(set) var isBusy = false

    init(
        displays: DisplayServicing,
        inputs: MonitorInputServicing,
        settings: CoordinatorSettings = .default,
        settleDelay: TimeInterval = 0.4,
        postPhaseDelay: TimeInterval = 0,
        wakeDelay: TimeInterval = 0,
        clock: @escaping () -> Date = { Date() }
    ) {
        self.displays = displays
        self.inputs = inputs
        self.settings = settings
        self.settleDelay = settleDelay
        self.postPhaseDelay = postPhaseDelay
        self.wakeDelay = wakeDelay
        self.clock = clock
    }

    // MARK: - Entry points

    func activate(profile: Profile, trigger: ActivationTrigger) -> ActivationReport {
        guard !isBusy else {
            return report(
                profile: profile,
                trigger: trigger,
                succeeded: false,
                issues: [ActivationIssue(.matching, "Another activation is already running.")],
                warnings: [],
                recovery: .notRequired
            )
        }
        isBusy = true
        defer { isBusy = false }

        let validationIssues = ProfileValidator.validate(profile)
        if !validationIssues.isEmpty {
            return report(
                profile: profile,
                trigger: trigger,
                succeeded: false,
                issues: validationIssues.map { ActivationIssue(.validation, $0.description) },
                warnings: [],
                recovery: .notRequired
            )
        }

        var issues: [ActivationIssue] = []
        var warnings: [ActivationIssue] = []
        var notes: [String] = []

        let snapshot = displays.snapshot()
        guard let assignments = resolveAssignments(profile, snapshot: snapshot, trigger: trigger, issues: &issues) else {
            return report(profile: profile, trigger: trigger, succeeded: false, issues: issues, warnings: warnings, recovery: .notRequired)
        }

        let plan = ResolvedLayoutPlan(profile: profile, assignments: assignments, snapshot: snapshot)
        let layoutProblems = displays.validate(plan, against: snapshot)
        if !layoutProblems.isEmpty {
            issues.append(contentsOf: layoutProblems.map { ActivationIssue(.validation, $0.description) })
            return report(profile: profile, trigger: trigger, succeeded: false, issues: issues, warnings: warnings, recovery: .notRequired)
        }

        // Preflight input targets: wake them, then check capabilities and
        // rollback values. Only displays named by an explicit input action.
        var inputTargets: [(target: DisplayTarget, display: DisplayInfo, desired: MonitorInput)] = []
        for target in profile.targets {
            guard let desired = target.input else { continue }
            guard let liveID = assignments[target.id], let display = snapshot.display(withLiveID: liveID) else {
                issues.append(ActivationIssue(.validation, "\(target.displayName) is not connected for its input action."))
                return report(profile: profile, trigger: trigger, succeeded: false, issues: issues, warnings: warnings, recovery: .notRequired)
            }
            inputTargets.append((target, display, desired))
        }

        if !inputTargets.isEmpty {
            var wokeAny = false
            for item in inputTargets where inputs.wakeDisplay(item.display) {
                wokeAny = true
            }
            if wokeAny && wakeDelay > 0 {
                Thread.sleep(forTimeInterval: wakeDelay)
            }
        }

        var pending: [PendingInput] = []
        for item in inputTargets {
            let target = item.target
            let display = item.display
            let desired = item.desired

            switch inputs.capability(for: display) {
            case .supported:
                break
            case let .unsupported(reason):
                issues.append(ActivationIssue(.validation, "\(display.displayName) does not support input switching: \(reason)"))
                return report(profile: profile, trigger: trigger, succeeded: false, issues: issues, warnings: warnings, recovery: .notRequired)
            case let .unverified(reason):
                warnings.append(ActivationIssue(.inputApply, "\(display.displayName): input control is unverified. \(reason)"))
            }

            var prior: MonitorInput?
            do {
                prior = try inputs.readInput(for: display)
            } catch {
                // Manual activation is user-initiated and is the only way to
                // bring a handed-off monitor back. Proceed without rollback;
                // automatic activation still refuses.
                if settings.unreadableInputPolicy == .block && trigger != .manual {
                    issues.append(ActivationIssue(
                        .validation,
                        "\(display.displayName) cannot report its current input, so the switch could not be undone. \(error.localizedDescription)"
                    ))
                    return report(
                        profile: profile,
                        trigger: trigger,
                        succeeded: false,
                        issues: issues,
                        warnings: warnings,
                        recovery: .notRequired,
                        notes: notes
                    )
                }
                warnings.append(ActivationIssue(.inputApply, "\(display.displayName): current input is unreadable, so rollback will not be possible."))
            }

            if let prior, prior.code == desired.code {
                notes.append("\(display.displayName) is already on \(prior.name); no input command was sent.")
                continue
            }

            pending.append(PendingInput(
                targetID: target.id,
                liveID: display.liveID,
                displayName: display.displayName,
                identity: display.identity,
                desired: desired,
                prior: prior
            ))
        }

        let capture = displays.captureLayout(from: snapshot)
        var changedInputs = Set<UUID>()
        var layoutAttempted = false

        // A display that is both switched and disabled must receive its input
        // command first; disabling it can remove the DDC path.
        let order: ActivationOrder = profile.targets.contains {
            $0.layout?.isDisabled == true && $0.input != nil
        } ? .inputsFirst : settings.activationOrder

        do {
            switch order {
            case .layoutFirst:
                layoutAttempted = true
                try applyLayout(plan)
                pauseBetweenPhases()
                try applyInputs(pending, changed: &changedInputs, warnings: &warnings)
            case .inputsFirst:
                try applyInputs(pending, changed: &changedInputs, warnings: &warnings)
                pauseBetweenPhases()
                layoutAttempted = true
                try applyLayout(plan)
            }
            return report(profile: profile, trigger: trigger, succeeded: true, issues: issues, warnings: warnings, recovery: .notRequired, notes: notes)
        } catch let failure as Failure {
            issues.append(failure.issue)
            let recovery = recover(
                capture: capture,
                pending: pending,
                changedInputs: changedInputs,
                layoutAttempted: layoutAttempted,
                order: order
            )
            return report(profile: profile, trigger: trigger, succeeded: false, issues: issues, warnings: warnings, recovery: recovery, notes: notes)
        } catch {
            issues.append(ActivationIssue(.layoutApply, error.localizedDescription))
            let recovery = recover(
                capture: capture,
                pending: pending,
                changedInputs: changedInputs,
                layoutAttempted: layoutAttempted,
                order: order
            )
            return report(profile: profile, trigger: trigger, succeeded: false, issues: issues, warnings: warnings, recovery: recovery, notes: notes)
        }
    }

    /// Evaluates automatic activation. Returns nil when no profile matched, so
    /// the caller can stay silent.
    func evaluateAutomatic(profiles: [Profile], trigger: ActivationTrigger) -> ActivationReport? {
        guard !isBusy else { return nil }
        let snapshot = displays.snapshot()
        switch Matcher().select(from: profiles, snapshot: snapshot) {
        case .none:
            return nil
        case let .conflict(_, reason):
            return report(
                profile: nil,
                trigger: trigger,
                succeeded: false,
                issues: [ActivationIssue(.matching, reason + " Nothing was changed.")],
                warnings: [],
                recovery: .notRequired
            )
        case let .matched(plan):
            guard let profile = profiles.first(where: { $0.id == plan.profileID }) else { return nil }
            return activate(profile: profile, trigger: trigger)
        }
    }

    private func pauseBetweenPhases() {
        if postPhaseDelay > 0 {
            Thread.sleep(forTimeInterval: postPhaseDelay)
        }
    }

    // MARK: - Resolution

    private func resolveAssignments(
        _ profile: Profile,
        snapshot: DisplaySnapshot,
        trigger: ActivationTrigger,
        issues: inout [ActivationIssue]
    ) -> [UUID: UInt32]? {
        let allowExtra = trigger == .manual && settings.manualMatchingPolicy == .targetsAvailable
        switch Matcher().evaluate(profile: profile, snapshot: snapshot, allowExtraDisplays: allowExtra) {
        case let .matched(plan):
            return plan.assignments
        case let .noMatch(reason):
            issues.append(ActivationIssue(.matching, reason))
            return nil
        case let .ambiguous(reason):
            issues.append(ActivationIssue(.matching, reason + " Nothing was changed."))
            return nil
        }
    }

    // MARK: - Apply

    private func applyLayout(_ plan: ResolvedLayoutPlan) throws {
        do {
            try displays.apply(plan)
        } catch {
            throw Failure(issue: ActivationIssue(.layoutApply, error.localizedDescription))
        }
        if settleDelay > 0 {
            Thread.sleep(forTimeInterval: settleDelay)
        }
        try verifyLayout(plan)
    }

    private func verifyLayout(_ plan: ResolvedLayoutPlan) throws {
        let snapshot = displays.snapshot()
        let mirrorSecondaryIDs = mirrorSecondaryTargetIDs(in: plan)

        for placement in plan.placements {
            let observed = snapshot.display(withLiveID: placement.liveID)
                ?? placement.identity.flatMap { identity in snapshot.displays.first { $0.identity == identity } }

            if placement.layout.isDisabled {
                // A display that has left macOS entirely is also not driving
                // video, so absence satisfies the request.
                if let observed, observed.isActive {
                    throw Failure(issue: ActivationIssue(
                        .layoutVerify,
                        "\(placement.displayName) is still active after being disabled."
                    ))
                }
                continue
            }

            // Mirror members inherit the source's position, mode, rotation, and
            // primary state. Only the mirror relationship is theirs to verify.
            if mirrorSecondaryIDs.contains(placement.targetID) {
                guard let observed else {
                    throw Failure(issue: ActivationIssue(
                        .layoutVerify,
                        "\(placement.displayName) is not visible after applying the layout."
                    ))
                }
                if !observed.isMirrored {
                    throw Failure(issue: ActivationIssue(
                        .layoutVerify,
                        "\(placement.displayName) is not mirrored after applying the layout."
                    ))
                }
                continue
            }

            guard let observed else {
                throw Failure(issue: ActivationIssue(.layoutVerify, "\(placement.displayName) is not visible after applying the layout."))
            }
            if let requested = placement.layout.mode {
                guard let current = observed.currentMode else {
                    throw Failure(issue: ActivationIssue(
                        .layoutVerify,
                        "\(placement.displayName) did not report a display mode after applying \(requested.summary)."
                    ))
                }
                if !requested.isClose(to: current) {
                    throw Failure(issue: ActivationIssue(
                        .layoutVerify,
                        "\(placement.displayName) reports \(current.summary) instead of \(requested.summary)."
                    ))
                }
            }
            if observed.rotationDegrees != placement.layout.rotationDegrees {
                throw Failure(issue: ActivationIssue(
                    .layoutVerify,
                    "\(placement.displayName) is rotated \(observed.rotationDegrees)° instead of \(placement.layout.rotationDegrees)°."
                ))
            }
            if abs(observed.origin.x - placement.layout.origin.x) > 1 || abs(observed.origin.y - placement.layout.origin.y) > 1 {
                throw Failure(issue: ActivationIssue(
                    .layoutVerify,
                    "\(placement.displayName) is at a different position than requested."
                ))
            }
            if observed.isPrimary != placement.layout.isPrimary {
                throw Failure(issue: ActivationIssue(
                    .layoutVerify,
                    "\(placement.displayName) did not become \(placement.layout.isPrimary ? "the primary display" : "secondary")."
                ))
            }
            if placement.layout.isMirrored != observed.isMirrored {
                throw Failure(issue: ActivationIssue(
                    .layoutVerify,
                    placement.layout.isMirrored
                        ? "\(placement.displayName) is not mirroring as requested."
                        : "\(placement.displayName) is still mirroring but should not be."
                ))
            }
        }
    }

    private func applyInputs(
        _ pending: [PendingInput],
        changed: inout Set<UUID>,
        warnings: inout [ActivationIssue]
    ) throws {
        var unconfirmed = Set<UUID>()
        for item in pending.sorted(by: { $0.targetID.uuidString < $1.targetID.uuidString }) {
            guard let display = currentDisplay(for: item) else {
                throw Failure(issue: ActivationIssue(.inputApply, "\(item.displayName) disconnected before its input could be changed."))
            }
            do {
                let outcome = try inputs.setInput(item.desired, for: display)
                changed.insert(item.targetID)
                if case let .unconfirmed(reason) = outcome {
                    unconfirmed.insert(item.targetID)
                    warnings.append(ActivationIssue(
                        .inputVerify,
                        "\(item.displayName): switched, but the result could not be confirmed. \(reason)"
                    ))
                }
            } catch let error as InputServiceError {
                switch error {
                case .unsupported, .unavailable:
                    throw Failure(issue: ActivationIssue(.inputApply, "\(item.displayName): \(error.localizedDescription)"))
                case .unreadable, .commandFailed, .outcomeUnverified:
                    // The write may have taken effect; include it in rollback.
                    changed.insert(item.targetID)
                    throw Failure(issue: ActivationIssue(.inputApply, "\(item.displayName): \(error.localizedDescription)"))
                }
            } catch {
                changed.insert(item.targetID)
                throw Failure(issue: ActivationIssue(.inputApply, "\(item.displayName): \(error.localizedDescription)"))
            }
        }

        for item in pending where changed.contains(item.targetID) && !unconfirmed.contains(item.targetID) {
            guard let display = currentDisplay(for: item), case .supported = inputs.capability(for: display) else { continue }
            if let observed = try? inputs.readInput(for: display), observed.code != item.desired.code {
                throw Failure(issue: ActivationIssue(
                    .inputVerify,
                    "\(item.displayName) still reports \(observed.name) instead of \(item.desired.name)."
                ))
            }
        }
    }

    // MARK: - Recovery

    private func recover(
        capture: LayoutCapture,
        pending: [PendingInput],
        changedInputs: Set<UUID>,
        layoutAttempted: Bool,
        order: ActivationOrder
    ) -> RecoveryStatus {
        var messages: [String] = []
        var sawUnverified = false
        var sawFailure = false

        func restoreInputs() {
            for item in pending where changedInputs.contains(item.targetID) {
                guard let prior = item.prior else {
                    sawUnverified = true
                    messages.append("\(item.displayName): its original input was never read. Set it manually.")
                    continue
                }
                guard let display = currentDisplay(for: item) else {
                    sawFailure = true
                    messages.append("\(item.displayName) is unreachable. Restore its input to \(prior.name) manually.")
                    continue
                }
                do {
                    _ = try inputs.setInput(prior, for: display)
                } catch {
                    sawFailure = true
                    messages.append("\(item.displayName) could not be returned to \(prior.name): \(error.localizedDescription)")
                }
            }
        }

        func restoreLayout() {
            do {
                try displays.restore(capture)
                let after = displays.snapshot()
                let missingCount = capture.displays.filter { captured in
                    !after.displays.contains { $0.identity == captured.identity }
                }.count
                if missingCount > 0 {
                    sawFailure = true
                    messages.append("\(missingCount) display(s) did not return. Restore the layout in System Settings → Displays.")
                }
            } catch {
                sawFailure = true
                messages.append("The previous display layout could not be restored: \(error.localizedDescription)")
            }
        }

        switch order {
        case .layoutFirst:
            restoreInputs()
            if layoutAttempted { restoreLayout() }
        case .inputsFirst:
            if layoutAttempted { restoreLayout() }
            restoreInputs()
        }

        if sawUnverified {
            return .unverified(messages: messages)
        }
        if sawFailure {
            return .partial(messages: messages)
        }
        return .complete
    }

    // MARK: - Helpers

    private func mirrorSecondaryTargetIDs(in plan: ResolvedLayoutPlan) -> Set<UUID> {
        var groups: [Int: [Placement]] = [:]
        for placement in plan.placements where !placement.layout.isDisabled {
            guard let group = placement.layout.mirrorGroup else { continue }
            groups[group, default: []].append(placement)
        }

        var secondaries = Set<UUID>()
        for members in groups.values where members.count >= 2 {
            let explicitSourceID = members.compactMap { $0.layout.mirrorSourceTargetID }.first
            let source = members.first { $0.targetID == explicitSourceID }
                ?? plan.primaryPlacement.flatMap { primary in
                    members.first { $0.targetID == primary.targetID }
                }
                ?? members.min { $0.liveID < $1.liveID }
            guard let source else { continue }
            secondaries.formUnion(members.filter { $0.targetID != source.targetID }.map(\.targetID))
        }
        return secondaries
    }

    private func currentDisplay(for item: PendingInput) -> DisplayInfo? {
        let snapshot = displays.snapshot()
        if let byLiveID = snapshot.display(withLiveID: item.liveID), byLiveID.identity == item.identity {
            return byLiveID
        }
        let candidates = snapshot.displays.filter { $0.identity == item.identity }
        // A replacement or duplicate unit is never assumed to be the target.
        return candidates.count == 1 ? candidates[0] : nil
    }

    private func report(
        profile: Profile?,
        trigger: ActivationTrigger,
        succeeded: Bool,
        issues: [ActivationIssue],
        warnings: [ActivationIssue],
        recovery: RecoveryStatus,
        notes: [String] = []
    ) -> ActivationReport {
        ActivationReport(
            profileID: profile?.id,
            profileName: profile?.name,
            trigger: trigger,
            succeeded: succeeded,
            issues: issues,
            warnings: warnings,
            recovery: recovery,
            finishedAt: clock(),
            notes: notes
        )
    }
}
