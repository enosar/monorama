import CoreGraphics
import Foundation

/// A fully resolved arrangement that a display service can commit as one
/// transaction.
///
/// Planning is kept free of Core Graphics calls so the arrangement rules can be
/// tested without touching real displays. The service supplies the live
/// display list; the planner decides what to write.
struct DesiredLayout: Equatable {
    struct Entry: Equatable {
        var liveID: CGDirectDisplayID
        var origin: Point
        var mode: DisplayModeSpec?
        var isDisabled: Bool
        /// Mirrored members follow their source; their own mode and origin are
        /// not applied.
        var isMirrorSecondary: Bool
    }

    struct MirrorGroup: Equatable {
        /// The display whose mode and origin govern the group.
        var source: CGDirectDisplayID
        /// Displays that mirror onto `source`.
        var secondaries: [CGDirectDisplayID]
    }

    var entries: [Entry]
    var mirrorGroups: [MirrorGroup]
}

/// Turns a requested profile layout, or a saved capture, into a `DesiredLayout`.
///
/// Origins are normalized so the anchor display sits at (0, 0), because macOS
/// treats the display at that point as the primary display. Mirror groups name
/// one source; every other member is a secondary that inherits the source's
/// mode and position.
enum DisplayLayoutPlanner {
    // MARK: - Apply

    static func plan(for resolved: ResolvedLayoutPlan) throws -> DesiredLayout {
        guard let anchor = resolved.primaryPlacement
            ?? resolved.placements.first(where: { !$0.layout.isDisabled })
        else {
            // Only disabled displays: there is no arrangement to anchor, but
            // they still need to be turned off.
            guard !resolved.placements.isEmpty else {
                return DesiredLayout(entries: [], mirrorGroups: [])
            }
            return DesiredLayout(
                entries: resolved.placements.map { placement in
                    DesiredLayout.Entry(
                        liveID: placement.liveID,
                        origin: .zero,
                        mode: placement.layout.mode,
                        isDisabled: placement.layout.isDisabled,
                        isMirrorSecondary: false
                    )
                },
                mirrorGroups: []
            )
        }

        let delta = anchor.layout.origin

        var groupsByNumber: [Int: [Placement]] = [:]
        for placement in resolved.placements where !placement.layout.isDisabled {
            guard let group = placement.layout.mirrorGroup else { continue }
            groupsByNumber[group, default: []].append(placement)
        }

        var mirrorGroups: [DesiredLayout.MirrorGroup] = []
        var mirrorSecondaryIDs = Set<CGDirectDisplayID>()
        for number in groupsByNumber.keys.sorted() {
            guard let members = groupsByNumber[number] else { continue }
            guard members.count >= 2 else {
                throw DisplayServiceError.configurationFailed(
                    "Mirror group \(number) needs at least two connected displays."
                )
            }
            guard let source = mirrorSource(in: members, primary: resolved.primaryPlacement) else {
                continue
            }
            let secondaries = members.filter { $0.liveID != source.liveID }
            mirrorSecondaryIDs.formUnion(secondaries.map(\.liveID))
            mirrorGroups.append(DesiredLayout.MirrorGroup(
                source: source.liveID,
                secondaries: secondaries.map(\.liveID).sorted()
            ))
        }

        let entries = resolved.placements.map { placement in
            entry(
                for: placement,
                offset: delta,
                isMirrorSecondary: mirrorSecondaryIDs.contains(placement.liveID)
            )
        }

        return DesiredLayout(entries: entries, mirrorGroups: mirrorGroups)
    }

    /// An explicit source target wins, then the plan's primary display when it
    /// belongs to the group, then the lowest live ID.
    private static func mirrorSource(in members: [Placement], primary: Placement?) -> Placement? {
        let explicitSourceID = members.compactMap { $0.layout.mirrorSourceTargetID }.first
        return members.first { $0.targetID == explicitSourceID }
            ?? primary.flatMap { primary in
                members.first { $0.targetID == primary.targetID }
            }
            ?? members.min { $0.liveID < $1.liveID }
    }

    private static func entry(
        for placement: Placement,
        offset: Point,
        isMirrorSecondary: Bool
    ) -> DesiredLayout.Entry {
        DesiredLayout.Entry(
            liveID: placement.liveID,
            origin: Point(
                x: placement.layout.origin.x - offset.x,
                y: placement.layout.origin.y - offset.y
            ),
            mode: placement.layout.mode,
            isDisabled: placement.layout.isDisabled,
            isMirrorSecondary: isMirrorSecondary
        )
    }

    // MARK: - Restore

    static func restorePlan(
        _ capture: LayoutCapture,
        online: Set<CGDirectDisplayID>
    ) -> DesiredLayout {
        // Displays can disappear between capture and recovery. Configuring an
        // offline display would fail the whole transaction, so only displays
        // that are still online are restored; mirror groups are trimmed to
        // match.
        let displays = capture.displays.filter { online.contains($0.liveID) }
        let anchor = displays.first { $0.isPrimary && !$0.isDisabled }
            ?? displays.first {
                !$0.isDisabled && abs($0.origin.x) < 0.5 && abs($0.origin.y) < 0.5
            }
            ?? displays.first { !$0.isDisabled }
            ?? displays.first
        let anchorOrigin = anchor?.origin ?? .zero

        let entries = displays.map { display in
            DesiredLayout.Entry(
                liveID: display.liveID,
                origin: Point(
                    x: display.origin.x - anchorOrigin.x,
                    y: display.origin.y - anchorOrigin.y
                ),
                mode: display.mode,
                isDisabled: display.isDisabled,
                isMirrorSecondary: false
            )
        }

        let groups = mirrorGroups(in: capture, limitedTo: online).compactMap { ids -> DesiredLayout.MirrorGroup? in
            guard ids.count >= 2 else { return nil }
            let source = capture.displays.first {
                ids.contains($0.liveID) && $0.isPrimary
            }?.liveID ?? ids[0]
            return DesiredLayout.MirrorGroup(
                source: source,
                secondaries: ids.filter { $0 != source }
            )
        }

        return DesiredLayout(entries: entries, mirrorGroups: groups)
    }

    /// Rebuilds mirror groups from a capture. The captured primary becomes the
    /// source when it is a member; otherwise the lowest live ID does.
    private static func mirrorGroups(
        in capture: LayoutCapture,
        limitedTo online: Set<CGDirectDisplayID>
    ) -> [[CGDirectDisplayID]] {
        var groupsBySource: [CGDirectDisplayID: Set<CGDirectDisplayID>] = [:]
        for display in capture.displays
            where !display.isDisabled && !display.mirrorMemberIDs.isEmpty {
            var cluster = Set([display.liveID] + display.mirrorMemberIDs)
            cluster.formIntersection(online)
            guard cluster.count >= 2, let source = cluster.min() else { continue }
            groupsBySource[source, default: []].formUnion(cluster)
        }
        return groupsBySource.keys.sorted().compactMap { source in
            guard let cluster = groupsBySource[source], cluster.count >= 2 else { return nil }
            return cluster.sorted()
        }
    }
}
