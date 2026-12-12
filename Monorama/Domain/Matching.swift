import Foundation

/// The assignment of profile targets to live displays.
struct MatchPlan: Hashable, Sendable {
    var profileID: UUID
    var assignments: [UUID: UInt32]
}

enum ProfileMatch: Hashable, Sendable {
    case matched(MatchPlan)
    case noMatch(reason: String)
    case ambiguous(reason: String)
}

enum MatchSelection: Hashable, Sendable {
    case none
    case matched(MatchPlan)
    case conflict(profileIDs: [UUID], reason: String)
}

/// Exact display-set matching.
///
/// A profile matches only when its targets can be assigned one-to-one to every
/// display in the snapshot and there are no leftover displays on either side.
/// Matching is order-independent and never guesses when interchangeable units
/// would receive different settings.
struct Matcher: Sendable {
    func evaluate(profile: Profile, snapshot: DisplaySnapshot, allowExtraDisplays: Bool = false) -> ProfileMatch {
        let targets = profile.targets
        let displays = snapshot.displays

        guard !targets.isEmpty else {
            return .noMatch(reason: "The profile has no target displays.")
        }
        if !allowExtraDisplays, targets.count != displays.count {
            let direction = displays.count > targets.count ? "more displays are connected" : "some target displays are missing"
            return .noMatch(reason: "Profile expects \(targets.count) display(s); \(direction) (\(displays.count) connected).")
        }
        if allowExtraDisplays, displays.count < targets.count {
            return .noMatch(reason: "Profile expects \(targets.count) display(s); only \(displays.count) are connected.")
        }

        let matchings = allMatchings(targets: targets, displays: displays, requireAllDisplays: !allowExtraDisplays)
        switch matchings.count {
        case 0:
            return .noMatch(reason: "No connected display matches every target.")
        case 1:
            return .matched(MatchPlan(profileID: profile.id, assignments: matchings[0]))
        default:
            let first = matchings[0]
            if matchings.dropFirst().allSatisfy({ equivalent($0, first, targets: targets) }) {
                let canonical = matchings.sorted(by: canonicalOrder)[0]
                return .matched(MatchPlan(profileID: profile.id, assignments: canonical))
            }
            return .ambiguous(reason: "Multiple displays satisfy interchangeable targets with different settings or input actions.")
        }
    }

    /// Evaluates every profile and resolves the automatic-activation decision.
    ///
    /// Multiple matching profiles or an ambiguous assignment produce a
    /// conflict instead of a guess. Profile priority is a deliberately open
    /// product decision and is not implemented here.
    func select(from profiles: [Profile], snapshot: DisplaySnapshot) -> MatchSelection {
        var matched: [MatchPlan] = []
        var ambiguities: [String] = []

        for profile in profiles {
            switch evaluate(profile: profile, snapshot: snapshot) {
            case let .matched(plan):
                matched.append(plan)
            case let .ambiguous(reason):
                ambiguities.append("\(profile.name): \(reason)")
            case .noMatch:
                continue
            }
        }

        if matched.count == 1, ambiguities.isEmpty {
            return .matched(matched[0])
        }
        if matched.count > 1 {
            return .conflict(
                profileIDs: matched.map(\.profileID),
                reason: "More than one profile matches the connected displays."
            )
        }
        if !ambiguities.isEmpty {
            return .conflict(profileIDs: [], reason: ambiguities.joined(separator: " "))
        }
        return .none
    }

    // MARK: - One-to-one assignment

    private func allMatchings(
        targets: [DisplayTarget],
        displays: [DisplayInfo],
        requireAllDisplays: Bool = true,
        limit: Int = 24
    ) -> [[UUID: UInt32]] {
        var results: [[UUID: UInt32]] = []
        var used = Set<UInt32>()
        var current: [UUID: UInt32] = [:]

        func backtrack(_ index: Int) {
            if results.count >= limit { return }
            if index == targets.count {
                if !requireAllDisplays || used.count == displays.count {
                    results.append(current)
                }
                return
            }
            let target = targets[index]
            for display in displays where !used.contains(display.liveID) {
                guard target.selector.matches(display.identity) else { continue }
                used.insert(display.liveID)
                current[target.id] = display.liveID
                backtrack(index + 1)
                current.removeValue(forKey: target.id)
                used.remove(display.liveID)
                if results.count >= limit { return }
            }
        }

        backtrack(0)
        return results
    }

    /// Two assignments are equivalent when every live display receives the
    /// same effect payload. Swapping two identical targets changes nothing.
    private func equivalent(_ lhs: [UUID: UInt32], _ rhs: [UUID: UInt32], targets: [DisplayTarget]) -> Bool {
        let payloads = Dictionary(targets.map { ($0.id, $0.effectPayload) }) { first, _ in first }
        func signature(_ assignment: [UUID: UInt32]) -> Set<[String]> {
            Set(assignment.compactMap { targetID, liveID in
                guard let payload = payloads[targetID] else { return nil }
                return [String(liveID), String(describing: payload)]
            })
        }
        return signature(lhs) == signature(rhs)
    }

    /// Deterministic tie-break: prefer lower live display IDs per target order.
    private func canonicalOrder(_ lhs: [UUID: UInt32], _ rhs: [UUID: UInt32]) -> Bool {
        let left = lhs.sorted { $0.key.uuidString < $1.key.uuidString }.map(\.value)
        let right = rhs.sorted { $0.key.uuidString < $1.key.uuidString }.map(\.value)
        return left.lexicographicallyPrecedes(right)
    }
}
