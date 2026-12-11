import CoreGraphics
import Foundation
import MonitorCore
import MonitorHost
import Observation

/// State shown by the Preferences window and the "Primeiros passos" window. The app delegate pushes the
/// current values in (`update`); the views read them and call the action closures back.
@MainActor
@Observable
final class PreferencesModel {
    private(set) var login: LoginItemState = .notRegistered
    private(set) var permission: ScreenPermission = .denied
    private(set) var monitor: MonitorStatus = .ready
    private(set) var devices: [DeviceRecord] = []
    private(set) var server: ServerStatus = .starting
    private(set) var canPairNew = false
    /// The remembered device connected right now (marked in Aparelhos).
    private(set) var connectedDeviceId: String?
    /// `<LocalHostName>.local`, read once per server change (it shells out to scutil), never per redraw.
    private(set) var localName: String?
    private(set) var now = Date()
    /// After "Parear novo iPad…" in the window, the hint points at the menu (the PIN is shown there only).
    private(set) var pairHintShown = false
    /// The "Licenças de terceiros" sheet in "Sobre".
    var licensesShown = false

    var onToggleLogin: () -> Void = {}
    var onOpenScreenRecordingSettings: () -> Void = {}
    var onFixMonitor: (UInt32) -> Void = { _ in }
    var onForget: (String) -> Void = { _ in }
    var onPairNew: () -> Void = {}
    var onShowFirstSteps: () -> Void = {}
    var onExportCA: () -> Void = {}
    /// Where `tagpane-ca.crt` lives; set by the app (the file is public, the key is never touched).
    var tlsDirectory: URL?
    private(set) var interface: NetworkInterface?
    private(set) var caFileExists = false

    /// The app calls this often; only a real change touches the observed properties (no needless redraws).
    func update(
        login: LoginItemState, permission: ScreenPermission, monitor: MonitorStatus,
        devices: [DeviceRecord], server: ServerStatus, canPairNew: Bool, connectedDeviceId: String? = nil
    ) {
        if self.connectedDeviceId != connectedDeviceId { self.connectedDeviceId = connectedDeviceId }
        if self.login != login { self.login = login }
        if self.permission != permission { self.permission = permission }
        if self.monitor != monitor { self.monitor = monitor }
        if self.devices != devices { self.devices = devices; self.now = Date() }
        if self.server != server {
            self.server = server
            // One `route` and one `scutil` call per server change, not per redraw.
            localName = NetworkPreferences.localName()
            interface = InterfacePicker.pick(
                interfaces: LANDiscovery.currentInterfaces(), defaultRouteInterface: LANDiscovery.defaultRouteInterfaceName())
        }
        let exists = tlsDirectory.map { FileManager.default.fileExists(atPath: NetworkPreferences.caFile(in: $0).path) } ?? false
        if caFileExists != exists { caFileExists = exists }
        if self.canPairNew != canPairNew { self.canPairNew = canPairNew }
    }

    func pairRequested() { pairHintShown = true; onPairNew() }

    var general: GeneralPreferences { .make(login: login, permission: permission, monitor: monitor) }
    var deviceRows: [DevicePreferenceRow] { DevicePreferences.rows(from: devices, now: now, connectedDeviceId: connectedDeviceId) }

    var network: NetworkPreferences {
        .make(server: server, interface: interface, caFileExists: caFileExists, now: Date(), localName: localName)
    }

    var steps: [FirstStep] {
        var notAfter: Date?
        if case .running(_, _, let date) = server { notAfter = date }
        // The same .local address as Rede e certificado and the QR.
        return FirstSteps.make(
            permission: permission, monitor: monitor, certificateNotAfter: notAfter,
            address: NetworkPreferences.address(server: server, localName: localName), now: Date(),
            deviceCount: devices.count)
    }

    /// `CGPreflightScreenCaptureAccess` never prompts.
    static func currentPermission() -> ScreenPermission {
        CGPreflightScreenCaptureAccess() ? .granted : .denied
    }
}

/// Real system lookups behind `SystemStateCache`.
struct LiveSystemStateGateway: SystemStateGateway {
    func loginState() -> LoginItemState { SystemLoginItemService().status }
    func screenPermission() -> ScreenPermission { CGPreflightScreenCaptureAccess() ? .granted : .denied }
}
