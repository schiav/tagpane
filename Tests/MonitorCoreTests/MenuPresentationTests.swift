import Foundation
import Testing
@testable import MonitorCore

@Suite struct MenuPresentationTests {
    func state(
        pin: String? = nil, pending: SessionPendingRequest? = nil, paired: Bool = false,
        phase: SessionPhase = .sourceReady, lastError: SessionErrorInfo? = nil
    ) -> SessionPublicState {
        SessionPublicState(
            pin: pin.map { PairingPIN(digits: $0) }, pending: pending, paired: paired, phase: phase,
            source: nil, lastError: lastError)
    }
    let running = ServerStatus.running(host: "192.168.1.33", port: 8443)

    @Test func waitingShowsServerAddressPinAndOnlyNewPinEnabled() {
        let m = MenuPresentation.makePT(server: running, session: state(pin: "123456"))
        #expect(m.serverLine.contains("https://192.168.1.33:8443"))
        #expect(m.sessionLine == "Aguardando o iPad")
        // The PIN stays hidden until the user chose "Parear novo iPad…".
        #expect(!m.pinVisible)
        let asked = MenuPresentation.makePT(server: running, session: state(pin: "123456"), pairingRequested: true)
        #expect(asked.pinVisible)
        #expect(asked.pinLine == "Código: 123 456 (vale 5 min)")
        #expect(!m.canApprove && !m.canReject && !m.canStopSession)
        #expect(m.canPairNew && !m.pairNeedsConfirmation)
    }

    @Test func pairNewStaysEnabledWhileStreamingButAsksFirst() {
        let m = MenuPresentation.makePT(server: running, session: state(paired: true, phase: .streaming), pairingRequested: true)
        #expect(m.canPairNew && m.pairNeedsConfirmation)
        #expect(!m.pinVisible)   // the PIN only shows once the session ended
        #expect(!m.canShowPin)
        let stopping = MenuPresentation.makePT(server: running, session: state(paired: true, phase: .stopping))
        #expect(!stopping.canPairNew)
        let off = MenuPresentation.makePT(server: .failed(.portInUse(8443)), session: state(paired: true, phase: .streaming))
        #expect(!off.canPairNew && !off.pairNeedsConfirmation)
        let confirmation = PairReplaceConfirmation.make(strings: .ptBR)
        #expect(confirmation.message == "Parear outro iPad vai desconectar o iPad atual.")
        #expect(confirmation.confirmButton == "Desconectar e parear" && confirmation.cancelButton == "Cancelar")
    }

    @Test func pendingRequestEnablesApproveRejectAndShowsWho() {
        let m = MenuPresentation.makePT(
            server: running,
            session: state(pending: SessionPendingRequest(ip: "192.168.1.20", userAgent: "iPad UA")))
        #expect(m.sessionLine.contains("192.168.1.20") && m.sessionLine.contains("iPad UA"))
        #expect(m.canApprove && m.canReject)
        #expect(!m.canPairNew)
    }

    @Test func pairedWaitingForVideoCanBeStopped() {
        let m = MenuPresentation.makePT(server: running, session: state(paired: true, phase: .negotiating))
        #expect(m.sessionLine == "Pareado, aguardando vídeo")
        #expect(m.canStopSession && !m.canApprove)
        #expect(m.canPairNew && m.pairNeedsConfirmation)   // F-GP3b: enabled; pairing another iPad asks first
        #expect(!m.pinVisible)
    }

    @Test func requestedButExpiredPinSaysSo() {
        let m = MenuPresentation.makePT(server: running, session: state(pin: nil), pairingRequested: true)
        #expect(m.pinVisible)
        #expect(m.pinLine == "Código expirado. Use Parear novo iPad… de novo.")
    }

    @Test func pinIsNeverVisibleWhilePairedOrPending() {
        let paired = MenuPresentation.makePT(
            server: running, session: state(pin: "123456", paired: true, phase: .negotiating), pairingRequested: true)
        #expect(!paired.pinVisible)
        let pending = MenuPresentation.makePT(
            server: running, session: state(pin: "123456", pending: SessionPendingRequest(ip: "192.0.2.20", userAgent: "")),
            pairingRequested: true)
        #expect(!pending.pinVisible)
    }

    // MARK: Aparelhos

    func record(_ id: String, label: String, lastSeenAt: Int) -> DeviceRecord {
        DeviceRecord(deviceId: id, label: label, tokenHash: String(repeating: "0", count: 64), createdAt: 0, lastSeenAt: lastSeenAt, lastIP: "192.0.2.20")
    }

    @Test func noDevicesShowsDisabledPlaceholder() {
        let m = MenuPresentation.makePT(server: running, session: state())
        #expect(m.devices.isEmpty)
        #expect(m.devicesEmptyLine == "Nenhum iPad pareado")
    }

    @Test func devicesListLabelAndRelativeLastAccess() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let nowMs = 1_000_000_000
        let list = [
            record("a", label: "iPad mini", lastSeenAt: nowMs - 30_000),
            record("b", label: "iPad da sala", lastSeenAt: nowMs - 5 * 60_000),
            record("c", label: "iPad antigo", lastSeenAt: nowMs - 3 * 3_600_000),
            record("d", label: "iPad velho", lastSeenAt: nowMs - 2 * 86_400_000),
        ]
        let m = MenuPresentation.makePT(server: running, session: state(), devices: list, now: now)
        #expect(m.devices.map(\.deviceId) == ["a", "b", "c", "d"])
        #expect(m.devices.map(\.title) == ["iPad mini", "iPad da sala", "iPad antigo", "iPad velho"])
        #expect(m.devices.map(\.lastAccessLine) == [
            "Visto por último: agora", "Visto por último: há 5 min", "Visto por último: há 3 h", "Visto por último: há 2 dias"])
        #expect(m.forgetLabel == "Esquecer…")
        #expect(m.devicesEmptyLine == nil)
    }

    @Test func yesterdayAndConnectedMark() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let nowMs = 1_000_000_000
        let list = [
            record("a", label: "iPad mini", lastSeenAt: nowMs - 30 * 3_600_000),
            record("b", label: "iPad da sala", lastSeenAt: nowMs - 5 * 60_000),
        ]
        let session = SessionPublicState(
            pin: nil, pending: nil, paired: true, phase: .streaming, source: nil, lastError: nil, activeDeviceId: "b")
        let m = MenuPresentation.makePT(server: running, session: session, devices: list, now: now)
        #expect(m.devices[0].lastAccessLine == "Visto por último: ontem")
        #expect(m.devices.map(\.connected) == [false, true])
        #expect(m.devices.map(\.connectedLine) == [nil, "Conectado agora"])
        // The connected mark is part of the device list diff, so the submenu is rebuilt only when it changes.
        let idle = MenuPresentation.makePT(server: running, session: state(), devices: list, now: now)
        #expect(m.changes(from: idle).contains(.devices))
        #expect(idle.changes(from: idle).isEmpty)
    }

    @Test func futureLastSeenCountsAsJustNow() {
        let m = MenuPresentation.makePT(
            server: running, session: state(), devices: [record("a", label: "x", lastSeenAt: 2_000_000_000)],
            now: Date(timeIntervalSince1970: 1_000_000))
        #expect(m.devices[0].lastAccessLine == "Visto por último: agora")
    }

    @Test func forgetConfirmationNamesTheDeviceAndExplainsConsequence() {
        let c = ForgetConfirmation.make(label: "iPad mini", strings: .ptBR)
        #expect(c.title == "Esquecer “iPad mini”?")
        #expect(c.message.contains("volta para a tela Parear"))
        #expect(c.confirmButton == "Esquecer")
        #expect(c.cancelButton == "Cancelar")
    }

    @Test func lastErrorIsShown() {
        let err = SessionErrorInfo(code: .connectionLost, message: "Conexão com o iPad perdida.")
        let m = MenuPresentation.makePT(server: running, session: state(phase: .idle, lastError: err))
        #expect(m.sessionLine.contains("CONNECTION_LOST"))
    }

    @Test func portInUseShowsClearMessageAndDisablesEverything() {
        let m = MenuPresentation.makePT(server: .failed(.portInUse(8443)), session: state())
        #expect(m.serverLine.contains("PORT_IN_USE") && m.serverLine.contains("8443"))
        #expect(!m.canApprove && !m.canReject && !m.canPairNew && !m.canStopSession)
        #expect(!m.pinVisible)
    }

    @Test func startingServerShowsStarting() {
        let m = MenuPresentation.makePT(server: .starting, session: state(phase: .idle))
        #expect(m.serverLine.contains("Iniciando"))
        #expect(!m.canPairNew)
    }

    @Test func pinLineSplitsInTwoGroupsOfThree() {
        #expect(MenuPresentation.formatPIN("000789") == "000 789")
    }
}

@Suite struct MenuMonitorAndGlyphTests {
    let running = ServerStatus.running(host: "192.0.2.10", port: 8443)
    func state(pending: SessionPendingRequest? = nil, paired: Bool = false, phase: SessionPhase = .sourceReady) -> SessionPublicState {
        SessionPublicState(pin: nil, pending: pending, paired: paired, phase: phase, source: nil, lastError: nil)
    }

    @Test func missingMonitorShowsLineAndHelp() {
        let m = MenuPresentation.makePT(server: running, session: state(), monitor: .missing)
        #expect(m.monitorLine == "Monitor 1024 × 768 não encontrado")
        #expect(m.canShowMonitorHelp && m.fixableDisplayID == nil)
        #expect(m.glyph == .warn)
    }

    @Test func bringWindowsIsEnabledOnlyWhenTheTargetDisplayExists() {
        #expect(MenuPresentation.makePT(server: running, session: state(), monitor: .ready).canBringWindows)
        #expect(!MenuPresentation.makePT(server: running, session: state(), monitor: .missing).canBringWindows)
        let wrong = MonitorStatus.wrongResolution(displayID: 7, pixelWidth: 3840, pixelHeight: 2160)
        #expect(!MenuPresentation.makePT(server: running, session: state(), monitor: wrong).canBringWindows)
    }

    @Test func bringWindowsChangeIsReported() {
        let on = MenuPresentation.makePT(server: running, session: state(), monitor: .ready)
        let off = MenuPresentation.makePT(server: running, session: state(), monitor: .missing)
        #expect(on.changes(from: off).contains(.bringWindows))
        #expect(!on.changes(from: on).contains(.bringWindows))
    }

    @Test func wrongResolutionOffersFix() {
        let m = MenuPresentation.makePT(
            server: running, session: state(), monitor: .wrongResolution(displayID: 7, pixelWidth: 3840, pixelHeight: 2160))
        #expect(m.monitorLine == "Resolução do monitor: 3840 × 2160")
        #expect(m.fixableDisplayID == 7 && !m.canShowMonitorHelp)
    }

    @Test func glyphPerState() {
        #expect(MenuPresentation.makePT(server: running, session: state()).glyph == .idle)
        #expect(MenuPresentation.makePT(server: .starting, session: state()).glyph == .busy)
        #expect(MenuPresentation.makePT(server: running, session: state(pending: SessionPendingRequest(ip: "192.0.2.20", userAgent: ""))).glyph == .ask)
        #expect(MenuPresentation.makePT(server: running, session: state(paired: true, phase: .negotiating)).glyph == .busy)
        #expect(MenuPresentation.makePT(server: running, session: state(paired: true, phase: .streaming)).glyph == .live)
        #expect(MenuPresentation.makePT(server: .failed(.noLocalNetwork), session: state()).glyph == .offline)
        #expect(MenuPresentation.makePT(server: .failed(.portInUse(8443)), session: state()).glyph == .warn)
        let soon = ServerStatus.running(host: "192.0.2.10", port: 8443, certificateNotAfter: Date().addingTimeInterval(86_400 * 5))
        #expect(MenuPresentation.makePT(server: soon, session: state()).glyph == .warn)
        // Streaming wins over a monitor warning.
        #expect(MenuPresentation.makePT(server: running, session: state(paired: true, phase: .streaming), monitor: .missing).glyph == .live)
    }

    @Test func missingPermissionWarnsButStreamingWins() {
        #expect(MenuPresentation.makePT(server: running, session: state(), screenPermissionDenied: true).glyph == .warn)
        #expect(MenuPresentation.makePT(server: running, session: state(), screenPermissionDenied: false).glyph == .idle)
        let live = state(paired: true, phase: .streaming)
        #expect(MenuPresentation.makePT(server: running, session: live, screenPermissionDenied: true).glyph == .live)
    }

    @Test func monitorAndGlyphChangesAreReported() {
        let a = MenuPresentation.makePT(server: running, session: state())
        let b = MenuPresentation.makePT(server: running, session: state(), monitor: .missing)
        let c = b.changes(from: a)
        #expect(c.contains(.monitor) && c.contains(.glyph) && !c.contains(.serverLine))
        #expect(a.changes(from: a).isEmpty)
    }
}

extension MenuPresentation {
    /// pt-BR texts regardless of the machine's language (the tests compare exact strings).
    static func makePT(
        server: ServerStatus, session: SessionPublicState, sendFps: Int? = nil, devices: [DeviceRecord] = [],
        pairingRequested: Bool = false, monitor: MonitorStatus = .ready, screenPermissionDenied: Bool = false,
        now: Date = Date()
    ) -> MenuPresentation {
        make(
            server: server, session: session, sendFps: sendFps, devices: devices, pairingRequested: pairingRequested,
            monitor: monitor, screenPermissionDenied: screenPermissionDenied, now: now, strings: .ptBR)
    }
}
