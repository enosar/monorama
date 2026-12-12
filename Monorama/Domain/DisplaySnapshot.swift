import Foundation

/// Live information about one connected display.
///
/// `liveID` is a transient macOS display identifier. It is valid only for the
/// lifetime of the current configuration and must never be persisted.
struct DisplayInfo: Identifiable, Hashable, Sendable {
    var liveID: UInt32
    var identity: DisplayIdentity
    var displayName: String
    var origin: Point
    var rotationDegrees: Int
    var currentMode: DisplayModeSpec?
    var supportedModes: [DisplayModeSpec]
    /// Live IDs of displays reported as mirroring this one, excluding itself.
    var mirrorMemberIDs: [UInt32]
    /// False when macOS is not driving the display (disabled).
    var isActive: Bool = true

    var id: UInt32 { liveID }

    var isPrimary: Bool {
        abs(origin.x) < 0.5 && abs(origin.y) < 0.5
    }

    var isMirrored: Bool {
        !mirrorMemberIDs.isEmpty
    }
}

struct DisplaySnapshot: Hashable, Sendable {
    var displays: [DisplayInfo]
    var capturedAt: Date

    static let empty = DisplaySnapshot(displays: [], capturedAt: .distantPast)

    func display(withLiveID id: UInt32) -> DisplayInfo? {
        displays.first { $0.liveID == id }
    }
}
