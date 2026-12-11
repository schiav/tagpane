import Foundation
@testable import MonitorCore
import Testing
@testable import MonitorHost

@Suite struct GeneralPreferencesTests {
    @Test func grantedPermissionHasNoSettingsShortcut() {
        let g = GeneralPreferences.make(login: .enabled, permission: .granted, monitor: .ready, strings: .ptBR)
        #expect(g.loginChecked)
        #expect(g.permissionLine == "Permitida")
        #expect(g.permissionGranted)
        #expect(!g.canOpenScreenRecordingSettings)
        #expect(g.monitorLine == "1024 × 768 · detectado")
        #expect(g.fixableDisplayID == nil)
    }

    @Test func deniedPermissionOffersSettings() {
        let g = GeneralPreferences.make(login: .notRegistered, permission: .denied, monitor: .ready, strings: .ptBR)
        #expect(!g.loginChecked)
        #expect(g.permissionLine == "Não permitida")
        #expect(!g.permissionGranted)
        #expect(g.canOpenScreenRecordingSettings)
        #expect(g.openSettingsTitle == "Abrir Ajustes do Sistema…")
    }

    @Test func loginHintExplainsApproval() {
        #expect(GeneralPreferences.make(login: .enabled, permission: .granted, monitor: .ready, strings: .ptBR).loginHint
            == "O macOS pode pedir aprovação em Itens de Início.")
        let waiting = GeneralPreferences.make(login: .requiresApproval, permission: .granted, monitor: .ready, strings: .ptBR)
        #expect(!waiting.loginChecked)
        #expect(waiting.loginHint == "Falta aprovar em Ajustes do Sistema › Itens de Início.")
    }

    @Test func monitorMissingAndWrongResolution() {
        let missing = GeneralPreferences.make(login: .enabled, permission: .granted, monitor: .missing, strings: .ptBR)
        #expect(missing.monitorLine == "Monitor 1024 × 768 não encontrado")
        #expect(missing.fixableDisplayID == nil)
        let wrong = GeneralPreferences.make(
            login: .enabled, permission: .granted, monitor: .wrongResolution(displayID: 7, pixelWidth: 3840, pixelHeight: 2160),
            strings: .ptBR)
        #expect(wrong.monitorLine == "Resolução do monitor: 3840 × 2160")
        #expect(wrong.fixableDisplayID == 7)
        #expect(wrong.fixTitle == "Corrigir para 1024 × 768")
    }
}

@Suite struct DevicePreferencesTests {
    private func record(_ id: String, label: String, ago minutes: Int, ip: String, now: Date) -> DeviceRecord {
        let nowMs = Int(now.timeIntervalSince1970 * 1000)
        return DeviceRecord(
            deviceId: id, label: label, tokenHash: "h", createdAt: 0,
            lastSeenAt: nowMs - minutes * 60_000, lastIP: ip)
    }

    @Test func rowsShowLabelLastAccessAndIP() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = DevicePreferences.rows(
            from: [
                record("a", label: "iPad mini · iOS 12.5.8", ago: 0, ip: "192.0.2.20", now: now),
                record("b", label: "iPad · iOS 12.5.1", ago: 3 * 1_440, ip: "192.0.2.41", now: now),
            ], now: now, strings: .ptBR)
        #expect(rows.map(\.deviceId) == ["a", "b"])
        #expect(rows[0].title == "iPad mini · iOS 12.5.8")
        #expect(rows[0].lastAccess == "agora")
        #expect(!rows[0].connected)
        #expect(rows[0].ip == "192.0.2.20")
        #expect(rows[1].lastAccess == "há 3 dias")
        #expect(rows[0].forgetTitle == "Esquecer…")
    }

    @Test func connectedDeviceIsMarkedAndYesterdayIsRelative() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = DevicePreferences.rows(
            from: [record("a", label: "x", ago: 3, ip: "192.0.2.20", now: now), record("b", label: "y", ago: 1_500, ip: "192.0.2.21", now: now)],
            now: now, connectedDeviceId: "a", strings: .ptBR)
        #expect(rows.map(\.connected) == [true, false])
        #expect(rows[0].lastAccess == "Conectado agora")
        #expect(rows[1].lastAccess == "ontem")
        #expect(DevicePreferences.lastSeenColumn(.ptBR) == "Visto por último")
    }

    @Test func emptyAndMissingIP() {
        #expect(DevicePreferences.emptyLine(.ptBR) == "Nenhum iPad pareado")
        let now = Date()
        let rows = DevicePreferences.rows(from: [record("a", label: "x", ago: 5, ip: "", now: now)], now: now, strings: .ptBR)
        #expect(rows[0].ip == "—")
        #expect(rows[0].lastAccess == "há 5 min")
    }
}

@Suite struct FirstStepsTests {
    private let day: TimeInterval = 86_400
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func steps(
        permission: ScreenPermission = .granted, monitor: MonitorStatus = .ready,
        notAfter: Date? = nil, address: String? = "https://example-mac.local:8443"
    ) -> [FirstStep] {
        FirstSteps.make(permission: permission, monitor: monitor, certificateNotAfter: notAfter ?? now.addingTimeInterval(200 * day), address: address, now: now, strings: .ptBR)
    }

    @Test func allEssentialsOkLeavesTwoManualSteps() {
        let s = steps()
        #expect(s.count == 5)
        #expect(s.map(\.done) == [true, true, true, false, false])
        #expect(s[0].title == "Gravação de Tela permitida")
        #expect(s[1].title == "Monitor 1024 × 768 detectado")
        #expect(s[2].title == "Certificado válido")
        #expect(s[3].title == "Instalar a autoridade no iPad")
        #expect(s[4].title == "Abrir no iPad e adicionar à Tela de Início")
        #expect(s[4].detail == "https://example-mac.local:8443")
    }

    @Test func permissionDeniedIsTodoWithSettingsAction() {
        let s = steps(permission: .denied)
        #expect(!s[0].done)
        #expect(s[0].title == "Permitir a Gravação de Tela")
        #expect(s[0].action == .openScreenRecordingSettings)
        #expect(s[0].actionTitle == "Abrir Ajustes do Sistema…")
    }

    @Test func monitorStepFollowsStatus() {
        let missing = steps(monitor: .missing)[1]
        #expect(!missing.done)
        #expect(missing.title == "Monitor 1024 × 768 não encontrado")
        #expect(missing.detail == "Ligue o adaptador HDMI ao Mac")
        #expect(missing.action == nil)

        let wrong = steps(monitor: .wrongResolution(displayID: 9, pixelWidth: 3840, pixelHeight: 2160))[1]
        #expect(!wrong.done)
        #expect(wrong.title == "Resolução do monitor: 3840 × 2160")
        #expect(wrong.action == .fixMonitorResolution(displayID: 9))
        #expect(wrong.actionTitle == "Corrigir para 1024 × 768")
    }

    @Test func certificateStepFollowsExpiry() {
        let valid = steps()[2]
        #expect(valid.done)
        #expect(valid.detail.hasPrefix("até "))
        let soon = steps(notAfter: now.addingTimeInterval(12 * day))[2]
        #expect(soon.done)
        #expect(soon.title == "Certificado vence em 12 dias")
        let expired = steps(notAfter: now.addingTimeInterval(-day))[2]
        #expect(!expired.done)
        #expect(expired.title == "Certificado vencido")
    }

    @Test func rememberedDeviceMarksTheTwoManualStepsDone() {
        let none = FirstSteps.make(permission: .granted, monitor: .ready, certificateNotAfter: nil, address: nil, now: now, deviceCount: 0, strings: .ptBR)
        #expect(none.map(\.done) == [true, true, false, false, false])
        let one = FirstSteps.make(
            permission: .granted, monitor: .ready, certificateNotAfter: now.addingTimeInterval(200 * day),
            address: "https://example-mac.local:8443", now: now, deviceCount: 1, strings: .ptBR)
        #expect(one.map(\.done) == [true, true, true, true, true])
        // A missing permission is still pending even with devices.
        let denied = FirstSteps.make(permission: .denied, monitor: .ready, certificateNotAfter: nil, address: nil, now: now, deviceCount: 2, strings: .ptBR)
        #expect(!denied[0].done && denied[3].done && denied[4].done)
    }

    @Test func installAuthorityStepOffersExportCA() {
        let s = steps()
        #expect(s[3].action == .exportCA)
        #expect(s[3].actionTitle == "Exportar CA…")
        #expect(s[4].action == nil)
    }

    @Test func windowDoesNotOpenByItselfWhenEverythingIsDone() {
        #expect(!FirstSteps.shouldShow(alreadySeen: false, permission: .granted, monitor: .ready, deviceCount: 1))
        #expect(!FirstSteps.shouldShow(alreadySeen: true, permission: .granted, monitor: .ready, deviceCount: 3))
        #expect(FirstSteps.shouldShow(alreadySeen: false, permission: .granted, monitor: .ready, deviceCount: 0))
        #expect(FirstSteps.shouldShow(alreadySeen: true, permission: .denied, monitor: .ready, deviceCount: 1))
        #expect(FirstSteps.shouldShow(alreadySeen: true, permission: .granted, monitor: .missing, deviceCount: 1))
    }

    @Test func noAddressYetKeepsLastStepTodoWithoutDetail() {
        let s = FirstSteps.make(permission: .granted, monitor: .ready, certificateNotAfter: nil, address: nil, now: now, strings: .ptBR)
        #expect(!s[2].done)
        #expect(s[2].title == "Certificado não verificado")
        #expect(s[4].detail == "Aguardando o servidor…")
    }

    @Test func shownOnFirstRunOrWhenEssentialIsMissing() {
        #expect(FirstSteps.shouldShow(alreadySeen: false, permission: .granted, monitor: .ready))
        #expect(!FirstSteps.shouldShow(alreadySeen: true, permission: .granted, monitor: .ready))
        #expect(FirstSteps.shouldShow(alreadySeen: true, permission: .denied, monitor: .ready))
        #expect(FirstSteps.shouldShow(alreadySeen: true, permission: .granted, monitor: .missing))
        #expect(FirstSteps.shouldShow(
            alreadySeen: true, permission: .granted,
            monitor: .wrongResolution(displayID: 1, pixelWidth: 1, pixelHeight: 1)))
    }
}
