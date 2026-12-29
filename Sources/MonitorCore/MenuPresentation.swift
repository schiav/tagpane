import Foundation

/// How close the server certificate is to its `notAfter`. Pure: the caller supplies `now`.
public enum CertificateExpiry: Equatable, Sendable {
    case unknown
    case valid
    /// Whole days left (0 = less than a day), always <= `warningDays`.
    case expiresSoon(days: Int)
    case expired

    /// The menu warns this many days before the expiry.
    public static let warningDays = 30

    public static func evaluate(notAfter: Date?, now: Date) -> CertificateExpiry {
        guard let notAfter else { return .unknown }
        let remaining = notAfter.timeIntervalSince(now)
        if remaining <= 0 { return .expired }
        let days = Int(remaining / 86_400)
        return days <= warningDays ? .expiresSoon(days: days) : .valid
    }

    /// Menu text; nil when there is nothing to warn about.
    public func menuLine(_ strings: Strings = .current) -> String? {
        switch self {
        case .unknown, .valid: nil
        case .expired: strings(.certExpired)
        case .expiresSoon(let days):
            switch days {
            case 0: strings(.certExpiresToday)
            case 1: strings(.certExpiresOneDay)
            default: strings(.certExpiresDays, days)
            }
        }
    }
}

/// Estado do servidor para o menu.
public enum ServerStatus: Equatable, Sendable {
    case starting
    /// `certificateNotAfter` is the server certificate's `notAfter`, read once at startup (nil if unknown).
    case running(host: String, port: Int, certificateNotAfter: Date? = nil)
    case failed(ServerStartIssue)
}

/// One remembered device in the "Devices" submenu.
public struct DeviceMenuItem: Equatable, Sendable {
    public let deviceId: String
    public let title: String
    /// "Visto por último: há 5 min".
    public let lastAccessLine: String
    /// This device is the one connected right now.
    public let connected: Bool
    /// "Connected now" for the connected device, nil otherwise (the green dot comes from the UI, not from the text).
    public let connectedLine: String?
    /// The saved touch control choice (check mark).
    public let touchAllowed: Bool

    public static func connectedMark(_ strings: Strings = .current) -> String { strings(.connectedNow) }

    static func make(_ r: DeviceRecord, now: Date, connected: Bool = false, strings: Strings = .current) -> DeviceMenuItem {
        DeviceMenuItem(
            deviceId: r.deviceId, title: strings.deviceName(r.label),
            lastAccessLine: strings(.lastSeen, elapsedText(lastSeenAtMs: r.lastSeenAt, now: now, strings: strings)),
            connected: connected, connectedLine: connected ? connectedMark(strings) : nil, touchAllowed: r.allowsTouch)
    }

    /// "just now" / "5 min ago" / "3 h ago" / "yesterday" / "2 days ago", shared with the Preferences list.
    public static func elapsedText(lastSeenAtMs: Int, now: Date, strings: Strings = .current) -> String {
        let nowMs = Int(now.timeIntervalSince1970 * 1000)
        let minutes = max(0, nowMs - lastSeenAtMs) / 60_000
        switch minutes {
        case 0: return strings(.elapsedNow)
        case 1..<60: return strings(.elapsedMinutes, minutes)
        case 60..<1_440: return strings(.elapsedHours, minutes / 60)
        default:
            let days = minutes / 1_440
            return days == 1 ? strings(.elapsedYesterday) : strings(.elapsedDays, days)
        }
    }
}

/// Text of the confirmation alert shown before forgetting a device.
public struct ForgetConfirmation: Equatable, Sendable {
    public let title: String
    public let message: String
    public let confirmButton: String
    public let cancelButton: String

    public static func make(label: String, strings: Strings = .current) -> ForgetConfirmation {
        ForgetConfirmation(
            title: strings(.forgetTitle, strings.deviceName(label)), message: strings(.forgetMessage),
            confirmButton: strings(.forgetButton), cancelButton: strings(.cancelButton))
    }
}

/// Text of the alert shown before pairing another iPad while one is connected.
public struct PairReplaceConfirmation: Equatable, Sendable {
    public let message: String
    public let confirmButton: String
    public let cancelButton: String

    public static func make(strings: Strings = .current) -> PairReplaceConfirmation {
        PairReplaceConfirmation(
            message: strings(.pairReplaceMessage), confirmButton: strings(.pairReplaceButton),
            cancelButton: strings(.cancelButton))
    }
}

/// Itens do menu cujo conteúdo mudou entre duas apresentações. A UI só toca nesses (P32): reatribuir
/// título/estado, ou recriar o submenu, a cada tick de 0,25 s faz o menu piscar e o clique falhar.
public struct MenuChanges: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let serverLine = MenuChanges(rawValue: 1 << 0)
    public static let sessionLine = MenuChanges(rawValue: 1 << 1)
    public static let pin = MenuChanges(rawValue: 1 << 2)
    public static let certificate = MenuChanges(rawValue: 1 << 3)
    public static let approve = MenuChanges(rawValue: 1 << 4)
    public static let reject = MenuChanges(rawValue: 1 << 5)
    public static let pair = MenuChanges(rawValue: 1 << 6)
    /// A lista de aparelhos (id, rótulo ou texto de "último acesso") mudou: reconstrua o submenu.
    public static let devices = MenuChanges(rawValue: 1 << 7)
    public static let stop = MenuChanges(rawValue: 1 << 8)
    public static let monitor = MenuChanges(rawValue: 1 << 9)
    public static let glyph = MenuChanges(rawValue: 1 << 10)
    public static let bringWindows = MenuChanges(rawValue: 1 << 11)
    public static let all: MenuChanges = [
        .serverLine, .sessionLine, .pin, .certificate, .approve, .reject, .pair, .devices, .stop, .monitor, .glyph,
        .bringWindows,
    ]
}

/// O que o menu da barra mostra e quais itens ficam habilitados. Lógica pura (testável); a UI só aplica.
public struct MenuPresentation: Equatable, Sendable {
    public let serverLine: String
    public let sessionLine: String
    public let pinLine: String
    /// Certificate warning ("vence em N dias" / "vencido"); nil when the certificate is fine or unknown.
    public let certificateLine: String?
    public let canApprove: Bool
    public let canReject: Bool
    /// "Parear novo iPad…": enabled whenever the server is up and no request is pending (not while a stop is in
    /// progress). With a session active the click asks first (`pairNeedsConfirmation`), ends the session, then shows the PIN.
    public let canPairNew: Bool
    /// A session is active: pairing another iPad would disconnect it, so the UI confirms first.
    public let pairNeedsConfirmation: Bool
    /// The PIN can be shown right now (source ready, no request, no session): the old "pairable".
    public let canShowPin: Bool
    /// The PIN line is shown only after the user asked to pair a new iPad.
    public let pinVisible: Bool
    /// "Devices" submenu entries, oldest first; `devicesEmptyLine` replaces them when there are none.
    public let devices: [DeviceMenuItem]
    public let devicesEmptyLine: String?
    public let forgetLabel: String
    public let touchControlLabel: String
    public let canStopSession: Bool
    /// Monitor warning line ("não encontrado" / "Resolução do monitor: W × H"); nil when the monitor is fine.
    public let monitorLine: String?
    /// "Ajuda…" is offered when the monitor is missing.
    public let canShowMonitorHelp: Bool
    /// "Corrigir para 1024 × 768" is offered when the monitor is active at another resolution.
    public let fixableDisplayID: UInt32?
    public let glyph: StatusGlyph
    /// "Trazer janelas para a tela principal": enabled only when the 1024 × 768 target display exists.
    public let canBringWindows: Bool

    public static func make(server: ServerStatus, session: SessionPublicState, sendFps: Int? = nil,
        devices: [DeviceRecord] = [], pairingRequested: Bool = false, monitor: MonitorStatus = .ready,
        screenPermissionDenied: Bool = false, now: Date = Date(), strings: Strings = .current
    ) -> MenuPresentation {
        let serverLine: String
        var live = false
        var certificateLine: String?
        switch server {
        case .starting:
            serverLine = strings(.serverStarting)
        case .running(let host, let port, let notAfter):
            certificateLine = CertificateExpiry.evaluate(notAfter: notAfter, now: now).menuLine(strings)
            serverLine = strings(.serverRunning, host, port)
            live = true
        case .failed(let issue):
            serverLine = "\(issue.code): \(issue.message(strings))"
        }

        let sessionLine: String
        if let p = session.pending {
            let ua = p.userAgent.isEmpty ? "" : " (\(p.userAgent))"
            sessionLine = strings(.sessionPairRequest, p.ip, ua)
        } else if session.phase == .streaming {
            sessionLine = sendFps.map { strings(.sessionStreamingFps, $0) } ?? strings(.sessionStreaming)
        } else if session.paired {
            sessionLine = strings(.sessionPairedWaiting)
        } else if let e = session.lastError, session.phase != .sourceReady {
            sessionLine = strings(.sessionLastError, e.code.rawValue)
        } else {
            switch session.phase {
            case .sourceReady: sessionLine = strings(.sessionWaiting)
            case .stopping: sessionLine = strings(.sessionStopping)
            case .idle: sessionLine = live ? strings(.sessionPreparing) : strings(.sessionStopped)
            case .negotiating: sessionLine = strings(.sessionActive)
            case .streaming: sessionLine = sendFps.map { strings(.sessionStreamingFps, $0) } ?? strings(.sessionStreaming)
            }
        }

        let pairable = live && session.phase == .sourceReady && session.pending == nil && !session.paired
        let sessionActive = live && session.paired && session.phase != .stopping
        let canPairNew = pairable || sessionActive
        let pinVisible = pairingRequested && pairable
        let pinLine: String
        if !pinVisible {
            pinLine = ""
        } else if let pin = session.pin {
            pinLine = strings(.pinLine, formatPIN(pin.reveal()), PairingSettings().pinTTLms / 60_000)
        } else {
            pinLine = strings(.pinExpired)
        }

        let monitorWarns = monitor != .ready
        let glyph: StatusGlyph
        if case .failed(let issue) = server {
            glyph = issue == .noLocalNetwork ? .offline : .warn
        } else if session.pending != nil {
            glyph = .ask
        } else if session.phase == .streaming {
            glyph = .live
        } else if session.paired || session.phase == .negotiating || session.phase == .stopping {
            glyph = .busy
        } else if case .starting = server {
            glyph = .busy
        } else if certificateLine != nil || monitorWarns || screenPermissionDenied {
            glyph = .warn
        } else {
            glyph = .idle
        }
        var fixID: UInt32?
        if case .wrongResolution(let id, _, _) = monitor { fixID = id }

        return MenuPresentation(
            serverLine: serverLine, sessionLine: sessionLine, pinLine: pinLine,
            certificateLine: certificateLine,
            canApprove: live && session.pending != nil, canReject: live && session.pending != nil,
            canPairNew: canPairNew, pairNeedsConfirmation: sessionActive, canShowPin: pairable,
            pinVisible: pinVisible,
            devices: devices.map {
                DeviceMenuItem.make($0, now: now, connected: session.activeDeviceId == $0.deviceId, strings: strings)
            },
            devicesEmptyLine: devices.isEmpty ? strings(.devicesEmpty) : nil, forgetLabel: strings(.menuForget),
            touchControlLabel: strings(.menuTouchControl),
            canStopSession: live && session.paired,
            monitorLine: monitor.menuLine(strings), canShowMonitorHelp: monitor == .missing,
            fixableDisplayID: fixID, glyph: glyph, canBringWindows: monitor == .ready)
    }

    /// Diferença para a apresentação já aplicada (`nil` = nada aplicado ainda: tudo muda).
    public func changes(from old: MenuPresentation?) -> MenuChanges {
        guard let old else { return .all }
        var c: MenuChanges = []
        if serverLine != old.serverLine { c.insert(.serverLine) }
        if sessionLine != old.sessionLine { c.insert(.sessionLine) }
        if pinLine != old.pinLine || pinVisible != old.pinVisible { c.insert(.pin) }
        if certificateLine != old.certificateLine { c.insert(.certificate) }
        if canApprove != old.canApprove { c.insert(.approve) }
        if canReject != old.canReject { c.insert(.reject) }
        if canPairNew != old.canPairNew { c.insert(.pair) }
        if devices != old.devices || devicesEmptyLine != old.devicesEmptyLine || forgetLabel != old.forgetLabel {
            c.insert(.devices)
        }
        if canStopSession != old.canStopSession { c.insert(.stop) }
        if monitorLine != old.monitorLine || canShowMonitorHelp != old.canShowMonitorHelp
            || fixableDisplayID != old.fixableDisplayID { c.insert(.monitor) }
        if glyph != old.glyph { c.insert(.glyph) }
        if canBringWindows != old.canBringWindows { c.insert(.bringWindows) }
        return c
    }

    /// "123456" → "123 456" (só exibição).
    public static func formatPIN(_ digits: String) -> String {
        guard digits.count == 6 else { return digits }
        return "\(digits.prefix(3)) \(digits.suffix(3))"
    }
}
