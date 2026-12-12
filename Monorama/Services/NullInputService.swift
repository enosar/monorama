import Foundation

/// Default input service. It reports every path as unsupported rather than
/// pretending that a monitor can be switched.
final class NullInputService: MonitorInputServicing {
    func capability(for _: DisplayInfo) -> InputCapability {
        .unsupported(reason: "No DDC/CI backend is installed.")
    }

    func readInput(for _: DisplayInfo) throws -> MonitorInput {
        throw InputServiceError.unsupported("No DDC/CI backend is installed.")
    }

    func setInput(_: MonitorInput, for _: DisplayInfo) throws -> InputWriteOutcome {
        throw InputServiceError.unsupported("No DDC/CI backend is installed.")
    }
}
