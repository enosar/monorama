import Foundation

enum TopologyEvent: String, Codable, Sendable {
    case launch
    case wake
    case displayConnected
    case displayDisconnected
    case displayConfigurationChanged
}

/// Decides when topology noise becomes a single automatic evaluation.
///
/// Bursts of display callbacks are coalesced until the configuration has been
/// quiet for `settleInterval`. Changes caused by the app's own activation are
/// suppressed during a cooldown so an input switch cannot trigger a loop.
struct TopologyTriggerGate: Sendable {
    var settleInterval: TimeInterval
    var postActivationCooldown: TimeInterval

    private var pendingEventAt: Date?
    private var suppressedUntil: Date?

    init(settleInterval: TimeInterval = 1.5, postActivationCooldown: TimeInterval = 2.5) {
        self.settleInterval = settleInterval
        self.postActivationCooldown = postActivationCooldown
    }

    /// Call for every topology event. Returns false when the event is ignored
    /// because it was caused by the app's own activation.
    mutating func receive(_: TopologyEvent, at now: Date) -> Bool {
        if let until = suppressedUntil {
            if now < until {
                return false
            }
            suppressedUntil = nil
        }
        pendingEventAt = now
        return true
    }

    /// True once a received event has been quiet for the settle interval.
    mutating func shouldEvaluate(at now: Date) -> Bool {
        guard let pending = pendingEventAt, now.timeIntervalSince(pending) >= settleInterval else { return false }
        pendingEventAt = nil
        return true
    }

    /// Call after an activation (or a rollback) completes.
    mutating func noteActivationFinished(at now: Date) {
        pendingEventAt = nil
        suppressedUntil = now.addingTimeInterval(postActivationCooldown)
    }

    var hasPendingEvent: Bool {
        pendingEventAt != nil
    }
}
