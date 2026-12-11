import Foundation
import Testing
@testable import MonitorCore

@Suite struct CertificateExpiryTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func after(days: Double, plus seconds: Double = 0) -> Date { now.addingTimeInterval(days * 86_400 + seconds) }

    @Test func unknownWhenNoDate() {
        #expect(CertificateExpiry.evaluate(notAfter: nil, now: now) == .unknown)
        #expect(CertificateExpiry.unknown.menuLine(.ptBR) == nil)
    }

    @Test func validBeyondThirtyDays() {
        #expect(CertificateExpiry.evaluate(notAfter: after(days: 31), now: now) == .valid)
        #expect(CertificateExpiry.evaluate(notAfter: after(days: 30, plus: 3_600), now: now) == .expiresSoon(days: 30))
        #expect(CertificateExpiry.valid.menuLine(.ptBR) == nil)
    }

    @Test func expiresSoonCountsWholeDays() {
        #expect(CertificateExpiry.evaluate(notAfter: after(days: 12, plus: 60), now: now) == .expiresSoon(days: 12))
        #expect(CertificateExpiry.evaluate(notAfter: after(days: 30), now: now) == .expiresSoon(days: 30))
        #expect(CertificateExpiry.evaluate(notAfter: after(days: 1), now: now) == .expiresSoon(days: 1))
        #expect(CertificateExpiry.evaluate(notAfter: after(days: 0, plus: 3_600), now: now) == .expiresSoon(days: 0))
    }

    @Test func expiredAtOrAfterNotAfter() {
        #expect(CertificateExpiry.evaluate(notAfter: now, now: now) == .expired)
        #expect(CertificateExpiry.evaluate(notAfter: after(days: -5), now: now) == .expired)
    }

    @Test func menuTexts() {
        #expect(CertificateExpiry.expiresSoon(days: 12).menuLine(.ptBR) == "Certificado vence em 12 dias")
        #expect(CertificateExpiry.expiresSoon(days: 1).menuLine(.ptBR) == "Certificado vence em 1 dia")
        #expect(CertificateExpiry.expiresSoon(days: 0).menuLine(.ptBR) == "Certificado vence hoje")
        #expect(CertificateExpiry.expired.menuLine(.ptBR) == "Certificado vencido")
    }

    @Test func menuShowsWarningOnlyWhenRunning() {
        let st = SessionPublicState(pin: nil, pending: nil, paired: false, phase: .sourceReady, source: nil, lastError: nil)
        func line(_ s: ServerStatus) -> String? { MenuPresentation.makePT(server: s, session: st, now: now).certificateLine }
        #expect(line(.running(host: "192.0.2.10", port: 8443, certificateNotAfter: after(days: 12))) == "Certificado vence em 12 dias")
        #expect(line(.running(host: "192.0.2.10", port: 8443, certificateNotAfter: after(days: -1))) == "Certificado vencido")
        #expect(line(.running(host: "192.0.2.10", port: 8443, certificateNotAfter: after(days: 200))) == nil)
        #expect(line(.running(host: "192.0.2.10", port: 8443)) == nil)
        #expect(line(.starting) == nil)
    }
}
