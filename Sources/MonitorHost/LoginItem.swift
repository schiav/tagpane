import Foundation
import MonitorCore
import ServiceManagement

/// Login-item state, mirroring `SMAppService.Status` so the logic is testable without the system service.
public enum LoginItemState: Equatable, Sendable {
    case notRegistered
    case enabled
    /// Registered, but the user still has to approve it in System Settings → Login Items.
    case requiresApproval
    case notFound
}

/// Thin seam over `SMAppService.mainApp` (D-P6).
public protocol LoginItemService: Sendable {
    var status: LoginItemState { get }
    func register() throws
    func unregister() throws
    func openLoginItemsSettings()
}

/// Real implementation: `SMAppService.mainApp`. No helper, no plist.
public struct SystemLoginItemService: LoginItemService {
    public init() {}

    public var status: LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        case .notRegistered: .notRegistered
        @unknown default: .notRegistered
        }
    }
    public func register() throws { try SMAppService.mainApp.register() }
    public func unregister() throws { try SMAppService.mainApp.unregister() }
    public func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Menu item text and checkmark for "Open at login".
public struct LoginItemPresentation: Equatable, Sendable {
    public let title: String
    public let checked: Bool

    public static func make(_ state: LoginItemState, strings: Strings = .current) -> LoginItemPresentation {
        switch state {
        case .enabled: .init(title: strings(.menuLoginStart), checked: true)
        case .requiresApproval: .init(title: strings(.menuLoginApprove), checked: false)
        case .notRegistered, .notFound: .init(title: strings(.menuLoginStart), checked: false)
        }
    }
}

/// Result of a user action on the login item.
public enum LoginItemOutcome: Equatable, Sendable {
    case enabled
    case disabled
    /// The system wants the user's approval; Settings was opened.
    case needsApproval
    case failed(String)
}

public struct LoginItemController: Sendable {
    private let service: LoginItemService
    public init(service: LoginItemService = SystemLoginItemService()) { self.service = service }

    public var state: LoginItemState { service.status }

    /// Menu click: off → register, on → unregister, awaiting approval → open Settings.
    @discardableResult
    public func toggle() -> LoginItemOutcome {
        switch service.status {
        case .enabled:
            do { try service.unregister(); return .disabled } catch { return .failed("\(error)") }
        case .requiresApproval:
            service.openLoginItemsSettings()
            return .needsApproval
        case .notRegistered, .notFound:
            return enable()
        }
    }

    /// Registers unless already enabled; idempotent.
    @discardableResult
    public func enable() -> LoginItemOutcome {
        if service.status == .enabled { return .enabled }
        do { try service.register() } catch { return .failed("\(error)") }
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval:
            service.openLoginItemsSettings()
            return .needsApproval
        case .notRegistered, .notFound: return .failed("macOS did not register the login item.")
        }
    }
}
