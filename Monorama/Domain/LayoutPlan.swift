import Foundation

/// The state of all displays before an activation, saved so a failed
/// activation can be undone.
struct CapturedDisplay: Codable, Hashable, Sendable {
    var liveID: UInt32
    var identity: DisplayIdentity
    var origin: Point
    var rotationDegrees: Int
    var mode: DisplayModeSpec?
    var isPrimary: Bool
    var mirrorMemberIDs: [UInt32]
    /// True when the display was disabled before the activation.
    var isDisabled: Bool = false
}

struct LayoutCapture: Codable, Hashable, Sendable {
    var displays: [CapturedDisplay]

    init(displays: [CapturedDisplay]) {
        self.displays = displays
    }

    init(snapshot: DisplaySnapshot) {
        displays = snapshot.displays.map { display in
            CapturedDisplay(
                liveID: display.liveID,
                identity: display.identity,
                origin: display.origin,
                rotationDegrees: display.rotationDegrees,
                mode: display.currentMode,
                isPrimary: display.isPrimary,
                mirrorMemberIDs: display.mirrorMemberIDs,
                isDisabled: !display.isActive
            )
        }
    }
}

struct Placement: Hashable, Sendable {
    var targetID: UUID
    var liveID: UInt32
    var identity: DisplayIdentity?
    var displayName: String
    var layout: TargetLayout
}

/// A profile layout whose targets have been resolved to live displays.
struct ResolvedLayoutPlan: Hashable, Sendable {
    var profileID: UUID
    var profileName: String
    var placements: [Placement]

    var primaryPlacement: Placement? {
        placements.first { $0.layout.isPrimary && !$0.layout.isDisabled }
    }

    init(profile: Profile, assignments: [UUID: UInt32], snapshot: DisplaySnapshot? = nil) {
        profileID = profile.id
        profileName = profile.name
        var placements = profile.targets.compactMap { target -> Placement? in
            guard let layout = target.layout, let liveID = assignments[target.id] else { return nil }
            return Placement(
                targetID: target.id,
                liveID: liveID,
                identity: snapshot?.display(withLiveID: liveID)?.identity,
                displayName: target.displayName,
                layout: layout
            )
        }
        // macOS treats the display at (0,0) as primary. Normalize here so
        // validation, application, and verification all compare the same
        // coordinate space, even when the editor drew the primary elsewhere.
        if let primary = placements.first(where: { $0.layout.isPrimary && !$0.layout.isDisabled }) {
            let dx = primary.layout.origin.x
            let dy = primary.layout.origin.y
            for index in placements.indices {
                placements[index].layout.origin.x -= dx
                placements[index].layout.origin.y -= dy
            }
        }
        self.placements = placements
    }
}

enum LayoutIssue: Hashable, Sendable, CustomStringConvertible {
    case missingAssignment(target: String)
    case requestedModeUnavailable(target: String, requested: DisplayModeSpec)
    case rotationUnsupported(target: String, degrees: Int)
    case mirroringUnsupported(target: String)
    case displayNoLongerConnected(target: String)
    case builtInCannotBeDisabled(target: String)

    var description: String {
        switch self {
        case let .missingAssignment(target):
            return "\(target) is not connected."
        case let .requestedModeUnavailable(target, requested):
            return "\(target) does not support \(requested.summary)."
        case let .rotationUnsupported(target, degrees):
            return "\(target) cannot be rotated to \(degrees)° with the available display APIs."
        case let .mirroringUnsupported(target):
            return "Mirroring \(target) is not supported by the available display APIs."
        case let .displayNoLongerConnected(target):
            return "\(target) disconnected before its layout could be applied."
        case let .builtInCannotBeDisabled(target):
            return "\(target) is the built-in display and cannot be disabled."
        }
    }
}
