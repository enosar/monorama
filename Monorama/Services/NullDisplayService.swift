import Foundation

/// Stand-in display service used until the CoreGraphics adapter is installed.
/// It reports no displays so nothing can be applied by accident.
final class NullDisplayService: DisplayServicing {
    func snapshot() -> DisplaySnapshot {
        .empty
    }

    func captureLayout(from snapshot: DisplaySnapshot) -> LayoutCapture {
        LayoutCapture(snapshot: snapshot)
    }

    func validate(_ plan: ResolvedLayoutPlan, against snapshot: DisplaySnapshot) -> [LayoutIssue] {
        plan.placements.compactMap { placement in
            snapshot.display(withLiveID: placement.liveID) == nil
                ? .displayNoLongerConnected(target: placement.displayName)
                : nil
        }
    }

    func apply(_: ResolvedLayoutPlan) throws {
        throw DisplayServiceError.unsupported("The display adapter is not installed.")
    }

    func restore(_: LayoutCapture) throws {
        throw DisplayServiceError.unsupported("The display adapter is not installed.")
    }
}

enum DisplayServiceError: Error, LocalizedError, Hashable {
    case unsupported(String)
    case configurationFailed(String)

    var errorDescription: String? {
        switch self {
        case let .unsupported(message): return message
        case let .configurationFailed(message): return "The display configuration failed: \(message)"
        }
    }
}
