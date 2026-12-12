import Foundation

/// A point in the global display coordinate space.
///
/// macOS places the primary display's origin at (0, 0) and positions the other
/// displays relative to it. Values are stored as doubles so profiles survive
/// representation changes without spurious drift.
struct Point: Codable, Hashable, Sendable {
    var x: Double
    var y: Double

    static let zero = Point(x: 0, y: 0)
}
