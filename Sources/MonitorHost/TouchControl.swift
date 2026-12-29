import Foundation
import MonitorCore

/// The Accessibility calls touch control needs; injected so tests never read or prompt the real permission.
struct InputAccessibility: Sendable {
    /// Silent check; never prompts.
    let isTrusted: @Sendable () -> Bool
    /// Shows the system prompt.
    let request: @Sendable () -> Void
}

public enum TouchControlChange: Equatable, Sendable {
    case applied
    /// The permission was requested and the device stays off (ADR 0009: no polling).
    case needsAccessibility
    case unknownDevice
}

extension HostController {
    /// The user's menu action; the only place that asks for Accessibility on behalf of touch control.
    public func setTouchControl(deviceId: String, allowed: Bool) -> TouchControlChange {
        if allowed, !inputAccessibility.isTrusted() {
            inputAccessibility.request()
            return .needsAccessibility
        }
        return session.setTouchControl(deviceId: deviceId, allowed: allowed) ? .applied : .unknownDevice
    }
}
