import Foundation
import MonitorCore
import MonitorNet

// Pure presentation for the Preferences window (Geral, Aparelhos) and the "Primeiros passos" checklist.
// Texts come from the `Strings` catalog (pt-BR ones from design/tagpane-prototipo.html); the SwiftUI views only render these values.

/// Screen Recording permission as the app sees it (`CGPreflightScreenCaptureAccess`, which never prompts).
public enum ScreenPermission: Equatable, Sendable {
    case granted
    case denied
}

/// "General" tab.
public struct GeneralPreferences: Equatable, Sendable {
    public let loginChecked: Bool
    public let loginHint: String
    public let permissionLine: String
    public let permissionGranted: Bool
    /// The shortcut to System Settings is offered only while the permission is missing.
    public let canOpenScreenRecordingSettings: Bool
    public let monitorLine: String
    /// Set when the monitor exists but has the wrong resolution; the view then offers `fixTitle`.
    public let fixableDisplayID: UInt32?

    public let openSettingsTitle: String
    public let fixTitle: String

    public static func make(
        login: LoginItemState, permission: ScreenPermission, monitor: MonitorStatus, strings: Strings = .current
    ) -> GeneralPreferences {
        var fixID: UInt32?
        if case .wrongResolution(let id, _, _) = monitor { fixID = id }
        return GeneralPreferences(
            loginChecked: login == .enabled,
            loginHint: login == .requiresApproval ? strings(.loginHintApproval) : strings(.loginHintDefault),
            permissionLine: permission == .granted ? strings(.permissionAllowed) : strings(.permissionDenied),
            permissionGranted: permission == .granted,
            canOpenScreenRecordingSettings: permission != .granted,
            monitorLine: monitor.menuLine(strings) ?? strings(.monitorDetected),
            fixableDisplayID: fixID, openSettingsTitle: strings(.openSystemSettings), fixTitle: MonitorStatus.fixTitle(strings))
    }
}

/// One remembered device in the "Devices" tab.
public struct DevicePreferenceRow: Equatable, Sendable, Identifiable {
    public let deviceId: String
    public let title: String
    public let lastAccess: String
    public let ip: String
    /// This device is the one connected right now.
    public let connected: Bool
    public let forgetTitle: String
    public var id: String { deviceId }
}

public enum DevicePreferences {
    public static func emptyLine(_ strings: Strings = .current) -> String { strings(.devicesEmpty) }
    public static func pairTitle(_ strings: Strings = .current) -> String { strings(.menuPairNew) }
    public static func forgetHint(_ strings: Strings = .current) -> String { strings(.forgetHint) }
    public static func lastSeenColumn(_ strings: Strings = .current) -> String { strings(.columnLastSeen) }

    /// "5 min ago", or "Connected now" (shown with a green dot) for the device connected right now.
    public static func rows(
        from records: [DeviceRecord], now: Date, connectedDeviceId: String? = nil, strings: Strings = .current
    ) -> [DevicePreferenceRow] {
        records.map {
            let connected = $0.deviceId == connectedDeviceId
            let seen = DeviceMenuItem.elapsedText(lastSeenAtMs: $0.lastSeenAt, now: now, strings: strings)
            return DevicePreferenceRow(
                deviceId: $0.deviceId, title: strings.deviceName($0.label),
                lastAccess: connected ? DeviceMenuItem.connectedMark(strings) : seen,
                ip: $0.lastIP.isEmpty ? "—" : $0.lastIP, connected: connected, forgetTitle: strings(.menuForget))
        }
    }
}

/// What a checklist step's button does; the app maps it to the real action.
public enum FirstStepAction: Equatable, Sendable {
    case openScreenRecordingSettings
    case fixMonitorResolution(displayID: UInt32)
    /// Same safe action as "Export CA for the iPad…" in the network tab (a copy of the public CA, never the key).
    case exportCA
}

public struct FirstStep: Equatable, Sendable, Identifiable {
    public let id: Int
    public let done: Bool
    public let title: String
    public let detail: String
    public let action: FirstStepAction?
    public let actionTitle: String?
}

public enum FirstSteps {
    public static func heading(_ strings: Strings = .current) -> String { strings(.firstHeading) }
    public static func subheading(_ strings: Strings = .current) -> String { strings(.firstSubheading) }
    public static func laterTitle(_ strings: Strings = .current) -> String { strings(.firstLater) }

    /// The five steps of the prototype. The first three are checked live; the last two are manual.
    /// `address` is the server URL once it is running.
    public static func exportCATitle(_ strings: Strings = .current) -> String { strings(.firstExportShort) }

    /// The first three steps are checked live; the last two are done once at least one device is remembered
    /// (`deviceCount`): a device only gets there after installing the CA and opening the address on the iPad.
    public static func make(
        permission: ScreenPermission, monitor: MonitorStatus, certificateNotAfter: Date?, address: String?, now: Date,
        deviceCount: Int = 0, strings: Strings = .current
    ) -> [FirstStep] {
        var steps: [FirstStep] = []

        if permission == .granted {
            steps.append(FirstStep(id: 0, done: true, title: strings(.firstPermissionOK), detail: "", action: nil, actionTitle: nil))
        } else {
            steps.append(FirstStep(
                id: 0, done: false, title: strings(.firstPermissionAsk), detail: strings(.firstPermissionDetail),
                action: .openScreenRecordingSettings, actionTitle: strings(.openSystemSettings)))
        }

        switch monitor {
        case .ready:
            steps.append(FirstStep(id: 1, done: true, title: strings(.firstMonitorOK), detail: "", action: nil, actionTitle: nil))
        case .missing:
            steps.append(FirstStep(
                id: 1, done: false, title: MonitorStatus.missing.menuLine(strings) ?? "", detail: strings(.firstMonitorPlug),
                action: nil, actionTitle: nil))
        case .wrongResolution(let id, _, _):
            steps.append(FirstStep(
                id: 1, done: false, title: monitor.menuLine(strings) ?? "", detail: strings(.firstMonitorDetail),
                action: .fixMonitorResolution(displayID: id), actionTitle: MonitorStatus.fixTitle(strings)))
        }

        steps.append(certificateStep(notAfter: certificateNotAfter, now: now, strings: strings))

        steps.append(FirstStep(
            id: 3, done: deviceCount >= 1, title: strings(.firstInstallCA),
            detail: strings(.firstInstallCADetail), action: .exportCA, actionTitle: exportCATitle(strings)))
        steps.append(FirstStep(
            id: 4, done: deviceCount >= 1, title: strings(.firstOpenOnIPad),
            detail: address ?? strings(.addressWaiting), action: nil, actionTitle: nil))
        return steps
    }

    private static func certificateStep(notAfter: Date?, now: Date, strings: Strings) -> FirstStep {
        let expiry = CertificateExpiry.evaluate(notAfter: notAfter, now: now)
        switch expiry {
        case .unknown:
            return FirstStep(id: 2, done: false, title: strings(.firstCertUnknown), detail: "", action: nil, actionTitle: nil)
        case .expired:
            return FirstStep(id: 2, done: false, title: expiry.menuLine(strings) ?? "", detail: "", action: nil, actionTitle: nil)
        case .valid:
            return FirstStep(id: 2, done: true, title: strings(.firstCertValid), detail: strings(.firstUntil, strings.dateText(notAfter)), action: nil, actionTitle: nil)
        case .expiresSoon:
            return FirstStep(id: 2, done: true, title: expiry.menuLine(strings) ?? "", detail: strings(.firstUntil, strings.dateText(notAfter)), action: nil, actionTitle: nil)
        }
    }

    /// Opens on the first run, and again at launch while an essential item (permission, monitor) is missing.
    /// Never opens on its own when every step is done: permission, monitor, and at least one remembered device
    /// (which also covers the two manual steps). The certificate is not known yet at launch, so it does not count.
    public static func shouldShow(
        alreadySeen: Bool, permission: ScreenPermission, monitor: MonitorStatus, deviceCount: Int = 0
    ) -> Bool {
        if permission == .granted, monitor == .ready, deviceCount >= 1 { return false }
        return !alreadySeen || permission != .granted || monitor != .ready
    }
}

/// "Network and certificate" tab. Only public data is shown or exported (the CA certificate, never a key).
public struct NetworkPreferences: Equatable, Sendable {
    public let address: String?
    public let addressLine: String
    /// The URL encoded in the QR code; nil until the server runs.
    public let qrPayload: String?
    public let networkLine: String
    public let certificateLine: String
    public let certificateNeedsRenewal: Bool
    public let canExportCA: Bool

    public let exportTitle: String
    public let renewHint: String

    public static let caFileName = "tagpane-ca.crt"
    public static func caFile(in tlsDirectory: URL) -> URL { tlsDirectory.appendingPathComponent(caFileName) }

    /// `<LocalHostName>.local`, the same name the certificate and the server accept (`ServerIdentity`); nil if unsafe.
    public static func localName() -> String? { ServerIdentity.systemMDNSName() }

    /// The address the iPad opens: `https://<LocalHostName>.local:port` (the certificate's name). Only without a
    /// `.local` name does it fall back to the IP. Shared by the network tab, the QR and Getting started.
    public static func address(server: ServerStatus, localName: String?) -> String? {
        guard case .running(let host, let port, _) = server else { return nil }
        return "https://\(localName ?? host):\(port)"
    }

    public static func make(
        server: ServerStatus, interface: NetworkInterface?, caFileExists: Bool, now: Date, localName: String? = nil,
        strings: Strings = .current
    ) -> NetworkPreferences {
        let url = Self.address(server: server, localName: localName)
        var notAfter: Date?
        if case .running(_, _, let date) = server { notAfter = date }
        let expiry = CertificateExpiry.evaluate(notAfter: notAfter, now: now)
        let line: String
        var renew = false
        switch expiry {
        case .unknown: line = strings(.certUnknown)
        case .valid: line = strings(.certValidUntil, strings.dateText(notAfter))
        case .expiresSoon(let days):
            renew = true
            line = strings(.certExpiresLine, expiresText(days: days, strings), strings.dateText(notAfter))
        case .expired:
            renew = true
            line = strings(.certExpiredOn, strings.dateText(notAfter))
        }
        return NetworkPreferences(
            address: url, addressLine: url ?? strings(.addressWaiting), qrPayload: url,
            networkLine: interface.map { "\($0.name) · \($0.ipv4)" } ?? strings(.noLocalNetwork),
            certificateLine: line, certificateNeedsRenewal: renew, canExportCA: caFileExists,
            exportTitle: strings(.exportCA), renewHint: strings(.renewHint))
    }

    /// "expires today" / "expires in 1 day" / "expires in N days" (the menu line without the "Certificate" subject).
    private static func expiresText(days: Int, _ strings: Strings) -> String {
        days == 0 ? strings(.certLineToday) : days == 1 ? strings(.certLineOneDay) : strings(.certLineDays, days)
    }
}

/// "About" tab.
public enum AboutPreferences {
    public static let appName = "Tagpane"
    public static func tagline(_ strings: Strings = .current) -> String { strings(.aboutTagline) }
    public static func origin(_ strings: Strings = .current) -> String { strings(.aboutOrigin) }
    public static func licensesTitle(_ strings: Strings = .current) -> String { strings(.aboutLicenses) }

    public struct License: Equatable, Sendable, Identifiable {
        public let name: String
        public let license: String
        public var id: String { name }
    }

    /// Mirrors Package.resolved; update both together.
    public static let licenses: [License] = [
        License(name: "WebRTC", license: "BSD 3-Clause"),
        License(name: "swift-nio", license: "Apache 2.0"),
        License(name: "swift-nio-ssl", license: "Apache 2.0"),
        License(name: "swift-atomics", license: "Apache 2.0"),
        License(name: "swift-collections", license: "Apache 2.0"),
        License(name: "swift-system", license: "Apache 2.0"),
    ]

    public static func versionLine(version: String?, build: String?, strings: Strings = .current) -> String {
        guard let version, !version.isEmpty else { return strings(.aboutVersionDev) }
        guard let build, !build.isEmpty else { return strings(.aboutVersion, version) }
        return strings(.aboutVersionBuild, version, build)
    }
}
