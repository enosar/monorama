import Foundation

/// A physical input on an external monitor, expressed as a DDC/CI VCP 0x60
/// value. Names are labels for the UI, not capability claims: a monitor only
/// supports the subset it reports.
struct MonitorInput: Codable, Hashable, Sendable, Identifiable {
    var code: UInt16
    var name: String

    var id: UInt16 { code }

    /// Common VCP 0x60 values. Monitors are free to omit any of these.
    static let presets: [MonitorInput] = [
        MonitorInput(code: 0x01, name: "Analog 1"),
        MonitorInput(code: 0x03, name: "DVI 1"),
        MonitorInput(code: 0x04, name: "DVI 2"),
        MonitorInput(code: 0x0F, name: "DisplayPort 1"),
        MonitorInput(code: 0x10, name: "DisplayPort 2"),
        MonitorInput(code: 0x11, name: "HDMI 1"),
        MonitorInput(code: 0x12, name: "HDMI 2"),
        MonitorInput(code: 0x13, name: "HDMI 3"),
        MonitorInput(code: 0x14, name: "HDMI 4"),
        MonitorInput(code: 0x1B, name: "USB-C"),
    ]

    static func named(_ code: UInt16) -> MonitorInput? {
        presets.first { $0.code == code }
    }

    var displayLabel: String {
        "\(name) (0x\(String(code, radix: 16, uppercase: true)))"
    }
}

enum InputCapability: Hashable, Sendable {
    /// The path is known to accept input reads and writes.
    case supported
    /// The monitor or connection path is known not to support input control.
    case unsupported(reason: String)
    /// Nothing has proven that the path works or that it does not.
    case unverified(reason: String)
}

enum InputServiceError: Error, Hashable, Sendable, LocalizedError {
    case unsupported(String)
    case unreadable(String)
    case unavailable(String)
    case commandFailed(String)
    /// The write may or may not have taken effect; the caller must treat it as
    /// possibly applied and must not blindly retry.
    case outcomeUnverified(String)

    var errorDescription: String? {
        switch self {
        case let .unsupported(message): return "Input switching unsupported: \(message)"
        case let .unreadable(message): return "Current input unreadable: \(message)"
        case let .unavailable(message): return "Monitor unavailable: \(message)"
        case let .commandFailed(message): return "Input command failed: \(message)"
        case let .outcomeUnverified(message): return "Input command unconfirmed: \(message)"
        }
    }
}
