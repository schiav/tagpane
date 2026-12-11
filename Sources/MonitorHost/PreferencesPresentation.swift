import Foundation
import MonitorCore
import MonitorNet

// Pure presentation for the Preferences window (Geral, Aparelhos) and the "Primeiros passos" checklist.
// pt-BR texts come from design/tagpane-prototipo.html; the SwiftUI views only render these values.

/// Screen Recording permission as the app sees it (`CGPreflightScreenCaptureAccess`, which never prompts).
public enum ScreenPermission: Equatable, Sendable {
    case granted
    case denied
}

/// "Geral" tab.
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

    public let openSettingsTitle = "Abrir Ajustes do Sistema…"
    public let fixTitle = MonitorStatus.fixTitle

    public static func make(login: LoginItemState, permission: ScreenPermission, monitor: MonitorStatus) -> GeneralPreferences {
        var fixID: UInt32?
        if case .wrongResolution(let id, _, _) = monitor { fixID = id }
        return GeneralPreferences(
            loginChecked: login == .enabled,
            loginHint: login == .requiresApproval
                ? "Falta aprovar em Ajustes do Sistema › Itens de Início."
                : "O macOS pode pedir aprovação em Itens de Início.",
            permissionLine: permission == .granted ? "Permitida" : "Não permitida",
            permissionGranted: permission == .granted,
            canOpenScreenRecordingSettings: permission != .granted,
            monitorLine: monitor.menuLine ?? "1024 × 768 · detectado",
            fixableDisplayID: fixID)
    }
}

/// One remembered device in the "Aparelhos" tab.
public struct DevicePreferenceRow: Equatable, Sendable, Identifiable {
    public let deviceId: String
    public let title: String
    public let lastAccess: String
    public let ip: String
    /// This device is the one connected right now.
    public let connected: Bool
    public let forgetTitle = "Esquecer…"
    public var id: String { deviceId }
}

public enum DevicePreferences {
    public static let emptyLine = "Nenhum iPad pareado"
    public static let pairTitle = "Parear novo iPad…"
    public static let forgetHint = "Esquecer desconecta o aparelho e exige novo pareamento."

    public static let lastSeenColumn = "Visto por último"

    /// "há 5 min", or "Conectado agora" (shown with a green dot) for the device connected right now.
    public static func rows(from records: [DeviceRecord], now: Date, connectedDeviceId: String? = nil) -> [DevicePreferenceRow] {
        records.map {
            let connected = $0.deviceId == connectedDeviceId
            let seen = DeviceMenuItem.elapsedText(lastSeenAtMs: $0.lastSeenAt, now: now)
            return DevicePreferenceRow(
                deviceId: $0.deviceId, title: $0.label,
                lastAccess: connected ? DeviceMenuItem.connectedMark : seen,
                ip: $0.lastIP.isEmpty ? "—" : $0.lastIP, connected: connected)
        }
    }
}

/// What a checklist step's button does; the app maps it to the real action.
public enum FirstStepAction: Equatable, Sendable {
    case openScreenRecordingSettings
    case fixMonitorResolution(displayID: UInt32)
    /// Same safe action as "Exportar CA para o iPad…" in Rede e certificado (a copy of the public CA, never the key).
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
    public static let heading = "Bem-vindo ao Tagpane"
    public static let subheading = "Cinco passos, uma vez só. Depois o iPad conecta sozinho."
    public static let laterTitle = "Mais tarde"

    /// The five steps of the prototype. The first three are checked live; the last two are manual.
    /// `address` is the server URL once it is running.
    public static let exportCATitle = "Exportar CA…"

    /// The first three steps are checked live; the last two are done once at least one device is remembered
    /// (`deviceCount`): a device only gets there after installing the CA and opening the address on the iPad.
    public static func make(
        permission: ScreenPermission, monitor: MonitorStatus, certificateNotAfter: Date?, address: String?, now: Date,
        deviceCount: Int = 0
    ) -> [FirstStep] {
        var steps: [FirstStep] = []

        if permission == .granted {
            steps.append(FirstStep(id: 0, done: true, title: "Gravação de Tela permitida", detail: "", action: nil, actionTitle: nil))
        } else {
            steps.append(FirstStep(
                id: 0, done: false, title: "Permitir a Gravação de Tela",
                detail: "Sem ela o Mac não consegue enviar a imagem ao iPad.",
                action: .openScreenRecordingSettings, actionTitle: "Abrir Ajustes do Sistema…"))
        }

        switch monitor {
        case .ready:
            steps.append(FirstStep(id: 1, done: true, title: "Monitor 1024 × 768 detectado", detail: "", action: nil, actionTitle: nil))
        case .missing:
            steps.append(FirstStep(
                id: 1, done: false, title: MonitorStatus.missing.menuLine ?? "", detail: "Ligue o adaptador HDMI ao Mac",
                action: nil, actionTitle: nil))
        case .wrongResolution(let id, _, _):
            steps.append(FirstStep(
                id: 1, done: false, title: monitor.menuLine ?? "", detail: "O monitor precisa estar em 1024 × 768, sem HiDPI.",
                action: .fixMonitorResolution(displayID: id), actionTitle: MonitorStatus.fixTitle))
        }

        steps.append(certificateStep(notAfter: certificateNotAfter, now: now))

        steps.append(FirstStep(
            id: 3, done: deviceCount >= 1, title: "Instalar a autoridade no iPad",
            detail: "Exportar CA… e abrir no iPad por AirDrop", action: .exportCA, actionTitle: exportCATitle))
        steps.append(FirstStep(
            id: 4, done: deviceCount >= 1, title: "Abrir no iPad e adicionar à Tela de Início",
            detail: address ?? "Aguardando o servidor…", action: nil, actionTitle: nil))
        return steps
    }

    private static func certificateStep(notAfter: Date?, now: Date) -> FirstStep {
        let expiry = CertificateExpiry.evaluate(notAfter: notAfter, now: now)
        switch expiry {
        case .unknown:
            return FirstStep(id: 2, done: false, title: "Certificado não verificado", detail: "", action: nil, actionTitle: nil)
        case .expired:
            return FirstStep(id: 2, done: false, title: expiry.menuLine ?? "", detail: "", action: nil, actionTitle: nil)
        case .valid:
            return FirstStep(id: 2, done: true, title: "Certificado válido", detail: "até \(dateText(notAfter))", action: nil, actionTitle: nil)
        case .expiresSoon:
            return FirstStep(id: 2, done: true, title: expiry.menuLine ?? "", detail: "até \(dateText(notAfter))", action: nil, actionTitle: nil)
        }
    }

    public static func dateText(_ date: Date?) -> String {
        guard let date else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let c = calendar.dateComponents([.day, .month, .year], from: date)
        return String(format: "%02d/%02d/%04d", c.day ?? 0, c.month ?? 0, c.year ?? 0)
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

/// "Rede e certificado" tab. Only public data is shown or exported (the CA certificate, never a key).
public struct NetworkPreferences: Equatable, Sendable {
    public let address: String?
    public let addressLine: String
    /// The URL encoded in the QR code; nil until the server runs.
    public let qrPayload: String?
    public let networkLine: String
    public let certificateLine: String
    public let certificateNeedsRenewal: Bool
    public let canExportCA: Bool

    public let exportTitle = "Exportar CA para o iPad…"
    public let renewHint = "Como renovar: no Terminal, rode Scripts/setup-tls.sh --renew e instale a nova autoridade no iPad."

    public static let caFileName = "tagpane-ca.crt"
    public static func caFile(in tlsDirectory: URL) -> URL { tlsDirectory.appendingPathComponent(caFileName) }

    /// `<LocalHostName>.local`, the same name the certificate and the server accept (`ServerIdentity`); nil if unsafe.
    public static func localName() -> String? { ServerIdentity.systemMDNSName() }

    /// The address the iPad opens: `https://<LocalHostName>.local:port` (the certificate's name). Only without a
    /// `.local` name does it fall back to the IP. Shared by Rede e certificado, the QR and Primeiros passos.
    public static func address(server: ServerStatus, localName: String?) -> String? {
        guard case .running(let host, let port, _) = server else { return nil }
        return "https://\(localName ?? host):\(port)"
    }

    public static func make(
        server: ServerStatus, interface: NetworkInterface?, caFileExists: Bool, now: Date, localName: String? = nil
    ) -> NetworkPreferences {
        let url = Self.address(server: server, localName: localName)
        var notAfter: Date?
        if case .running(_, _, let date) = server { notAfter = date }
        let expiry = CertificateExpiry.evaluate(notAfter: notAfter, now: now)
        let line: String
        var renew = false
        switch expiry {
        case .unknown: line = "não verificado"
        case .valid: line = "válido até \(FirstSteps.dateText(notAfter)) · Tagpane Local CA"
        case .expiresSoon(let days):
            renew = true
            line = (days == 0 ? "vence hoje" : days == 1 ? "vence em 1 dia" : "vence em \(days) dias")
                + " · até \(FirstSteps.dateText(notAfter))"
        case .expired:
            renew = true
            line = "vencido em \(FirstSteps.dateText(notAfter))"
        }
        return NetworkPreferences(
            address: url, addressLine: url ?? "Aguardando o servidor…", qrPayload: url,
            networkLine: interface.map { "\($0.name) · \($0.ipv4)" } ?? "Sem rede local",
            certificateLine: line, certificateNeedsRenewal: renew, canExportCA: caFileExists)
    }
}

/// "Sobre" tab.
public enum AboutPreferences {
    public static let appName = "Tagpane"
    public static let tagline = "Transforma um iPad antigo em segundo monitor do Mac, pelo Wi-Fi."
    public static let origin = "Dedicado à minha filha, que prova todas as etiquetas da casa."
    public static let licensesTitle = "Licenças de terceiros…"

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

    public static func versionLine(version: String?, build: String?) -> String {
        guard let version, !version.isEmpty else { return "Versão de desenvolvimento" }
        guard let build, !build.isEmpty else { return "Versão \(version)" }
        return "Versão \(version) (\(build))"
    }
}
