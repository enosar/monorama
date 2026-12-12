import Foundation

/// Reads and applies macOS display configuration.
///
/// Implementations must not perform DDC/CI input queries; layout work is
/// independent of physical input control.
protocol DisplayServicing: AnyObject {
    func snapshot() -> DisplaySnapshot
    func captureLayout(from snapshot: DisplaySnapshot) -> LayoutCapture
    func validate(_ plan: ResolvedLayoutPlan, against snapshot: DisplaySnapshot) -> [LayoutIssue]
    func apply(_ plan: ResolvedLayoutPlan) throws
    func restore(_ capture: LayoutCapture) throws
}

/// Reads and writes physical monitor inputs.
///
/// Implementations must only be called for targets that carry an explicit
/// input action. They must never be used during layout capture or matching.
enum InputWriteOutcome: Hashable, Sendable {
    /// The monitor acknowledged the write and reported the requested input.
    case confirmed
    /// The write was accepted but the monitor could not confirm the result
    /// (for example because switching away removed the DDC path).
    case unconfirmed(String)
}

protocol MonitorInputServicing: AnyObject {
    func capability(for display: DisplayInfo) -> InputCapability
    func readInput(for display: DisplayInfo) throws -> MonitorInput
    @discardableResult
    func setInput(_ input: MonitorInput, for display: DisplayInfo) throws -> InputWriteOutcome
    /// Sends a DDC/CI power-on request (VCP 0xD6). Returns true when the
    /// request was acknowledged. A monitor can need a moment to wake.
    @discardableResult
    func wakeDisplay(_ display: DisplayInfo) -> Bool
    /// Inputs the monitor advertises for DDC/CI VCP 0x60, when it reports a
    /// capability string. `nil` means the set is unknown; callers fall back to
    /// the common presets.
    func supportedInputs(for display: DisplayInfo) -> [MonitorInput]?
}

extension MonitorInputServicing {
    @discardableResult
    func wakeDisplay(_: DisplayInfo) -> Bool { false }

    func supportedInputs(for _: DisplayInfo) -> [MonitorInput]? { nil }
}
