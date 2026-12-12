import Foundation

/// A display mode as the user sees it.
///
/// Logical and pixel dimensions are both retained because "scaling" is the
/// relationship between them. A profile that only stored pixels could not tell
/// a scaled mode from a native one.
struct DisplayModeSpec: Codable, Hashable, Sendable {
    var logicalWidth: Int
    var logicalHeight: Int
    var pixelWidth: Int
    var pixelHeight: Int
    var refreshRate: Double

    var isHiDPI: Bool {
        pixelWidth >= logicalWidth * 2 && pixelHeight >= logicalHeight * 2
    }

    var scaleDescription: String {
        let scale = Double(pixelWidth) / Double(max(logicalWidth, 1))
        if abs(scale - scale.rounded()) < 0.01 {
            return "\(Int(scale.rounded()))x"
        }
        return String(format: "%.2fx", scale)
    }

    var resolutionDescription: String {
        "\(logicalWidth)×\(logicalHeight)"
    }

    var summary: String {
        String(format: "%@ @ %.0f Hz (%@)", resolutionDescription, refreshRate, scaleDescription)
    }

    /// Refresh rates are compared with tolerance because the system may report
    /// values such as 59.94 and 60.0 for the same mode family.
    func isClose(to other: DisplayModeSpec) -> Bool {
        logicalWidth == other.logicalWidth
            && logicalHeight == other.logicalHeight
            && pixelWidth == other.pixelWidth
            && pixelHeight == other.pixelHeight
            && abs(refreshRate - other.refreshRate) < 0.1
    }
}
