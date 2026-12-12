import Foundation

enum ProfileValidationIssue: Hashable, Sendable, CustomStringConvertible {
    case emptyName
    case noTargets
    case duplicateTargetIDs
    case multiplePrimaryDisplays
    case invalidRotation(target: String, degrees: Int)
    case singletonMirrorGroup(group: Int, target: String)
    case duplicateDeviceSelector(display: String)
    case duplicateInputTarget(display: String)
    case noLayout
    case missingPrimary
    case disabledCannotBePrimary(target: String)
    case disabledCannotMirror(target: String)
    case builtInCannotBeDisabled(target: String)
    case invalidMirrorSource(target: String, reason: String)
    case storeUnavailable

    var description: String {
        switch self {
        case .emptyName:
            return "The profile needs a name."
        case .noTargets:
            return "A profile needs at least one target display."
        case .duplicateTargetIDs:
            return "Two targets share an internal identifier."
        case .multiplePrimaryDisplays:
            return "More than one display is marked as primary."
        case let .invalidRotation(target, degrees):
            return "\(target) has an unsupported rotation of \(degrees)°."
        case let .singletonMirrorGroup(group, target):
            return "Mirror group \(group) contains only \(target); mirroring needs at least two displays."
        case let .duplicateDeviceSelector(display):
            return "\(display) is targeted twice by device identity."
        case let .duplicateInputTarget(display):
            return "\(display) has more than one input action."
        case .noLayout:
            return "The profile does not define any display layout."
        case .missingPrimary:
            return "Choose one display as the primary display."
        case let .disabledCannotBePrimary(target):
            return "\(target) is disabled and cannot also be the primary display."
        case let .disabledCannotMirror(target):
            return "\(target) is disabled and cannot join a mirror group."
        case let .builtInCannotBeDisabled(target):
            return "\(target) is the built-in display and cannot be disabled by Monorama."
        case let .invalidMirrorSource(target, reason):
            return "\(target)'s mirror setting is invalid: \(reason)"
        case .storeUnavailable:
            return "The profile library could not be loaded, so changes cannot be saved."
        }
    }
}

enum ProfileValidator {
    static let validRotations = [0, 90, 180, 270]

    static func validate(_ profile: Profile) -> [ProfileValidationIssue] {
        var issues: [ProfileValidationIssue] = []

        if profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.emptyName)
        }
        if profile.targets.isEmpty {
            issues.append(.noTargets)
        }

        let targetIDs = profile.targets.map(\.id)
        if Set(targetIDs).count != targetIDs.count {
            issues.append(.duplicateTargetIDs)
        }

        let primaries = profile.targets.filter { $0.layout?.isPrimary == true }
        if primaries.count > 1 {
            issues.append(.multiplePrimaryDisplays)
        }

        var seenDeviceSelectors = Set<DeviceSelector>()
        var seenInputTargets = Set<UUID>()

        for target in profile.targets {
            if let layout = target.layout {
                if layout.isDisabled {
                    if target.selector.isBuiltInDisplay {
                        issues.append(.builtInCannotBeDisabled(target: target.displayName))
                    }
                    if layout.isPrimary {
                        issues.append(.disabledCannotBePrimary(target: target.displayName))
                    }
                    if layout.mirrorGroup != nil {
                        issues.append(.disabledCannotMirror(target: target.displayName))
                    }
                } else if !validRotations.contains(layout.rotationDegrees) {
                    issues.append(.invalidRotation(target: target.displayName, degrees: layout.rotationDegrees))
                }
            }
            if let device = target.selector.deviceSelector, !seenDeviceSelectors.insert(device).inserted {
                issues.append(.duplicateDeviceSelector(display: target.displayName))
            }
            if target.input != nil, !seenInputTargets.insert(target.id).inserted {
                issues.append(.duplicateInputTarget(display: target.displayName))
            }
        }

        if !profile.targets.contains(where: { $0.layout != nil }) {
            issues.append(.noLayout)
        } else if primaries.isEmpty {
            issues.append(.missingPrimary)
        }

        var groupMembership: [Int: [String]] = [:]
        for target in profile.targets {
            if let group = target.layout?.mirrorGroup {
                groupMembership[group, default: []].append(target.displayName)
            }
        }
        for (group, members) in groupMembership.sorted(by: { $0.key < $1.key }) where members.count < 2 {
            for member in members {
                issues.append(.singletonMirrorGroup(group: group, target: member))
            }
        }

        let targetsByID = Dictionary(
            profile.targets.map { ($0.id, $0) }
        ) { first, _ in first }
        for target in profile.targets {
            guard let layout = target.layout, let sourceID = layout.mirrorSourceTargetID else { continue }
            if sourceID == target.id {
                issues.append(.invalidMirrorSource(target: target.displayName, reason: "a display cannot mirror itself."))
                continue
            }
            guard let source = targetsByID[sourceID] else {
                issues.append(.invalidMirrorSource(target: target.displayName, reason: "the display it mirrors is not in this profile."))
                continue
            }
            if source.layout?.mirrorGroup != layout.mirrorGroup {
                issues.append(.invalidMirrorSource(target: target.displayName, reason: "both displays must be in the same mirror group."))
            } else if source.layout?.isDisabled == true {
                issues.append(.invalidMirrorSource(target: target.displayName, reason: "\(source.displayName) is disabled."))
            } else if source.layout?.mirrorSourceTargetID != nil {
                issues.append(.invalidMirrorSource(target: target.displayName, reason: "\(source.displayName) is itself mirroring another display."))
            }
        }

        return issues
    }

    static func isValid(_ profile: Profile) -> Bool {
        validate(profile).isEmpty
    }
}
