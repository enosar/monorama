import Foundation

/// Identity data reported by macOS for one display.
///
/// `serialNumber` is the only component that distinguishes two units of the
/// same model. A value of zero means the display did not report a usable
/// serial, so device-level matching must not be offered for it.
struct DisplayIdentity: Codable, Hashable, Sendable {
    var vendorNumber: UInt32
    var modelNumber: UInt32
    var serialNumber: UInt32
    var isBuiltIn: Bool

    var hasReliableDeviceIdentity: Bool {
        serialNumber != 0
    }

    var deviceSelector: DeviceSelector? {
        guard hasReliableDeviceIdentity else { return nil }
        return DeviceSelector(
            vendorNumber: vendorNumber,
            modelNumber: modelNumber,
            serialNumber: serialNumber,
            isBuiltIn: isBuiltIn
        )
    }

    var modelSelector: ModelSelector {
        ModelSelector(
            vendorNumber: vendorNumber,
            modelNumber: modelNumber,
            isBuiltIn: isBuiltIn
        )
    }
}

/// Matches one specific unit.
struct DeviceSelector: Codable, Hashable, Sendable {
    var vendorNumber: UInt32
    var modelNumber: UInt32
    var serialNumber: UInt32
    var isBuiltIn: Bool

    func matches(_ identity: DisplayIdentity) -> Bool {
        // A serial of zero cannot identify an individual unit.
        guard serialNumber != 0 else { return false }
        return identity.isBuiltIn == isBuiltIn
            && identity.vendorNumber == vendorNumber
            && identity.modelNumber == modelNumber
            && identity.serialNumber == serialNumber
    }
}

/// Matches any unit of a manufacturer/model combination.
///
/// This is an explicit opt-in used when someone wants a profile to work in a
/// different room or office with the same monitor model.
struct ModelSelector: Codable, Hashable, Sendable {
    var vendorNumber: UInt32
    var modelNumber: UInt32
    var isBuiltIn: Bool

    func matches(_ identity: DisplayIdentity) -> Bool {
        identity.isBuiltIn == isBuiltIn
            && identity.vendorNumber == vendorNumber
            && identity.modelNumber == modelNumber
    }
}

enum SelectorKind: String, Codable, Sendable {
    case device
    case model
}

/// How a profile target recognizes a display.
enum ProfileSelector: Codable, Hashable, Sendable {
    case device(DeviceSelector)
    case model(ModelSelector)

    var kind: SelectorKind {
        switch self {
        case .device: return .device
        case .model: return .model
        }
    }

    func matches(_ identity: DisplayIdentity) -> Bool {
        switch self {
        case let .device(selector): return selector.matches(identity)
        case let .model(selector): return selector.matches(identity)
        }
    }

    var deviceSelector: DeviceSelector? {
        if case let .device(selector) = self { return selector }
        return nil
    }

    var modelSelector: ModelSelector? {
        if case let .model(selector) = self { return selector }
        return nil
    }

    var isBuiltInDisplay: Bool {
        deviceSelector?.isBuiltIn ?? modelSelector?.isBuiltIn ?? false
    }

    static func preferred(for identity: DisplayIdentity) -> ProfileSelector {
        if let device = identity.deviceSelector {
            return .device(device)
        }
        return .model(identity.modelSelector)
    }
}

extension ProfileSelector {
    private enum CodingKeys: String, CodingKey {
        case kind
        case device
        case model
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(SelectorKind.self, forKey: .kind) {
        case .device:
            self = try .device(container.decode(DeviceSelector.self, forKey: .device))
        case .model:
            self = try .model(container.decode(ModelSelector.self, forKey: .model))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch self {
        case let .device(selector):
            try container.encode(selector, forKey: .device)
        case let .model(selector):
            try container.encode(selector, forKey: .model)
        }
    }
}
