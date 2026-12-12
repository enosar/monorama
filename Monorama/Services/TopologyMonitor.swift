import AppKit
import CoreGraphics

/// Reports display topology and wake events without binding callers to the
/// CoreGraphics-backed implementation.
protocol TopologyMonitoring: AnyObject {
    var onEvent: ((TopologyEvent) -> Void)? { get set }
}

/// Watches for display topology and wake events.
///
/// It only reports that something changed. Deciding whether a profile applies
/// belongs to `ActivationCoordinator`.
final class TopologyMonitor: TopologyMonitoring {
    var onEvent: ((TopologyEvent) -> Void)?

    private var wakeObserver: NSObjectProtocol?

    init() {
        CGDisplayRegisterReconfigurationCallback(Self.displayCallback, Unmanaged.passUnretained(self).toOpaque())
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onEvent?(.wake)
        }
    }

    deinit {
        CGDisplayRemoveReconfigurationCallback(Self.displayCallback, Unmanaged.passUnretained(self).toOpaque())
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    private static let displayCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard let userInfo else { return }
        if flags.contains(.beginConfigurationFlag) { return }
        let monitor = Unmanaged<TopologyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        let event: TopologyEvent
        if flags.contains(.addFlag) {
            event = .displayConnected
        } else if flags.contains(.removeFlag) {
            event = .displayDisconnected
        } else {
            event = .displayConfigurationChanged
        }
        DispatchQueue.main.async {
            monitor.onEvent?(event)
        }
    }
}
