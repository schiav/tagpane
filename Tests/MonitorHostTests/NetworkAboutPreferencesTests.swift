import Foundation
@testable import MonitorCore
import Testing
@testable import MonitorHost

@Suite struct NetworkPreferencesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let iface = NetworkInterface(name: "en1", ipv4: "192.0.2.10", flags: 0)

    @Test func runningServerShowsAddressQrNetworkAndValidity() {
        let notAfter = now.addingTimeInterval(200 * 86_400)
        let n = NetworkPreferences.make(
            server: .running(host: "example-mac.local", port: 8443, certificateNotAfter: notAfter),
            interface: iface, caFileExists: true, now: now, strings: .ptBR)
        #expect(n.address == "https://example-mac.local:8443")
        #expect(n.qrPayload == "https://example-mac.local:8443")
        #expect(n.networkLine == "en1 · 192.0.2.10")
        #expect(n.certificateLine.hasPrefix("válido até "))
        #expect(n.certificateLine.hasSuffix(" · Tagpane Local CA"))
        #expect(!n.certificateNeedsRenewal)
        #expect(n.canExportCA)
        #expect(n.exportTitle == "Exportar CA para o iPad…")
    }

    @Test func addressUsesTheLocalNameAndKeepsTheIPAsSecondaryInfo() {
        let server = ServerStatus.running(host: "192.0.2.10", port: 8443, certificateNotAfter: nil)
        let n = NetworkPreferences.make(server: server, interface: iface, caFileExists: true, now: now, localName: "example-mac.local", strings: .ptBR)
        #expect(n.address == "https://example-mac.local:8443")
        #expect(n.qrPayload == "https://example-mac.local:8443")
        #expect(n.networkLine == "en1 · 192.0.2.10")
        #expect(NetworkPreferences.address(server: server, localName: "example-mac.local") == "https://example-mac.local:8443")
        // Without a safe .local name the IP is the fallback.
        #expect(NetworkPreferences.address(server: server, localName: nil) == "https://192.0.2.10:8443")
        #expect(NetworkPreferences.address(server: .starting, localName: "example-mac.local") == nil)
    }

    @Test func expiringAndExpiredCertificatesPointToRenewal() {
        let soon = NetworkPreferences.make(
            server: .running(host: "h.local", port: 8443, certificateNotAfter: now.addingTimeInterval(5 * 86_400 + 60)),
            interface: iface, caFileExists: true, now: now, strings: .ptBR)
        #expect(soon.certificateLine.hasPrefix("vence em 5 dias · até "))
        #expect(soon.certificateNeedsRenewal)
        #expect(soon.renewHint == "Como renovar: no Terminal, rode Scripts/setup-tls.sh --renew e instale a nova autoridade no iPad.")
        let expired = NetworkPreferences.make(
            server: .running(host: "h.local", port: 8443, certificateNotAfter: now.addingTimeInterval(-10)),
            interface: iface, caFileExists: true, now: now, strings: .ptBR)
        #expect(expired.certificateLine.hasPrefix("vencido em "))
        #expect(expired.certificateNeedsRenewal)
    }

    @Test func notRunningHasNoAddressOrQr() {
        let n = NetworkPreferences.make(server: .starting, interface: nil, caFileExists: false, now: now, strings: .ptBR)
        #expect(n.address == nil)
        #expect(n.qrPayload == nil)
        #expect(n.addressLine == "Aguardando o servidor…")
        #expect(n.networkLine == "Sem rede local")
        #expect(n.certificateLine == "não verificado")
        #expect(!n.canExportCA)
    }

    @Test func caFilePathNeverPointsToKey() {
        let dir = URL(fileURLWithPath: "/tmp/example/tls")
        #expect(NetworkPreferences.caFile(in: dir).lastPathComponent == "tagpane-ca.crt")
    }
}

@Suite struct AboutPreferencesTests {
    @Test func versionLine() {
        #expect(AboutPreferences.versionLine(version: "1.0.0", build: "42", strings: .ptBR) == "Versão 1.0.0 (42)")
        #expect(AboutPreferences.versionLine(version: nil, build: nil, strings: .ptBR) == "Versão de desenvolvimento")
    }

    @Test func licensesListEveryResolvedDependency() {
        let names = AboutPreferences.licenses.map(\.name)
        for n in ["WebRTC", "swift-nio", "swift-nio-ssl", "swift-atomics", "swift-collections", "swift-system"] {
            #expect(names.contains(n))
        }
        #expect(AboutPreferences.licenses.allSatisfy { !$0.license.isEmpty })
    }

    @Test func staticTexts() {
        #expect(AboutPreferences.tagline(.ptBR) == "Transforma um iPad antigo em segundo monitor do Mac, pelo Wi-Fi.")
        #expect(AboutPreferences.licensesTitle(.ptBR) == "Licenças de terceiros…")
    }
}
