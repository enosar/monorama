import Foundation

/// A saved display configuration.
///
/// The three sections are deliberately independent:
/// - `targets` describes the display set that triggers automatic activation.
/// - Each target may carry a layout, an input action, or both.
/// - A target with an input action but no layout is valid; the display changes
///   input and is then no longer managed by macOS.
struct Profile: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var targets: [DisplayTarget]
    var notes: String

    init(id: UUID = UUID(), name: String, targets: [DisplayTarget], notes: String = "") {
        self.id = id
        self.name = name
        self.targets = targets
        self.notes = notes
    }

    var hasInputActions: Bool {
        targets.contains { $0.input != nil }
    }

    var primaryTarget: DisplayTarget? {
        targets.first { $0.layout?.isPrimary == true }
    }
}

/// One display the profile expects to see, plus what to do with it.
struct DisplayTarget: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    /// Label captured for the UI. Never used for matching.
    var displayName: String
    var selector: ProfileSelector
    var layout: TargetLayout?
    var input: MonitorInput?

    init(
        id: UUID = UUID(),
        displayName: String,
        selector: ProfileSelector,
        layout: TargetLayout? = nil,
        input: MonitorInput? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.selector = selector
        self.layout = layout
        self.input = input
    }

    var effectPayload: EffectPayload {
        EffectPayload(layout: layout, input: input)
    }
}

/// Two targets with the same payload are interchangeable for matching
/// purposes; swapping which physical unit receives them changes nothing.
struct EffectPayload: Hashable, Sendable {
    var layout: TargetLayout?
    var input: MonitorInput?
}

struct TargetLayout: Codable, Hashable, Sendable {
    var origin: Point
    var isPrimary: Bool
    var mode: DisplayModeSpec?
    var rotationDegrees: Int
    var mirrorGroup: Int?
    /// When mirrored, the target this display mirrors (the group source).
    /// `nil` for non-mirrored targets and for a group source.
    var mirrorSourceTargetID: UUID?
    /// When true, macOS stops driving this display while the profile is active.
    var isDisabled: Bool

    init(
        origin: Point = .zero,
        isPrimary: Bool = false,
        mode: DisplayModeSpec? = nil,
        rotationDegrees: Int = 0,
        mirrorGroup: Int? = nil,
        mirrorSourceTargetID: UUID? = nil,
        isDisabled: Bool = false
    ) {
        self.origin = origin
        self.isPrimary = isPrimary
        self.mode = mode
        self.rotationDegrees = rotationDegrees
        self.mirrorGroup = mirrorGroup
        self.mirrorSourceTargetID = mirrorSourceTargetID
        self.isDisabled = isDisabled
    }

    var isMirrored: Bool { mirrorGroup != nil }

    private enum CodingKeys: String, CodingKey {
        case origin
        case isPrimary
        case mode
        case rotationDegrees
        case mirrorGroup
        // Legacy key from earlier profiles. Kept so saved data still loads.
        case mirrorSourceTargetID = "mirrorMasterTargetID"
        case isDisabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        origin = try container.decodeIfPresent(Point.self, forKey: .origin) ?? .zero
        isPrimary = try container.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
        mode = try container.decodeIfPresent(DisplayModeSpec.self, forKey: .mode)
        rotationDegrees = try container.decodeIfPresent(Int.self, forKey: .rotationDegrees) ?? 0
        mirrorGroup = try container.decodeIfPresent(Int.self, forKey: .mirrorGroup)
        mirrorSourceTargetID = try container.decodeIfPresent(UUID.self, forKey: .mirrorSourceTargetID)
        isDisabled = try container.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
    }
}

/// User-facing role of a target, derived from its stored layout.
enum TargetPresentationMode: String, CaseIterable, Identifiable, Sendable {
    case extended
    case mirrored
    case disabled
    case unpositioned

    var id: String { rawValue }

    var label: String {
        switch self {
        case .extended: return "Extend"
        case .mirrored: return "Mirror"
        case .disabled: return "Disable"
        case .unpositioned: return "Leave layout unchanged"
        }
    }
}

extension DisplayTarget {
    var presentationMode: TargetPresentationMode {
        guard let layout else { return .unpositioned }
        if layout.isDisabled { return .disabled }
        // Only the display being mirrored is in "Mirror" mode. The group's
        // source stays an extended desktop display with its own mode/position.
        return layout.mirrorSourceTargetID == nil ? .extended : .mirrored
    }
}

extension Profile {
    /// The display this target mirrors, for member targets only. The group
    /// source returns nil because it is not mirroring another display.
    func mirrorSourceName(for target: DisplayTarget) -> String? {
        guard let layout = target.layout, layout.mirrorGroup != nil else { return nil }
        if let sourceID = layout.mirrorSourceTargetID {
            return targets.first { $0.id == sourceID }?.displayName
        }
        // Older profiles stored only a group number; use the group's primary.
        guard layout.isPrimary == false else { return nil }
        let siblings = targets.filter {
            $0.id != target.id && $0.layout?.mirrorGroup == layout.mirrorGroup
        }
        return (siblings.first { $0.layout?.isPrimary == true } ?? siblings.first)?.displayName
    }
}
