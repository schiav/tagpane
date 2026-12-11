import Foundation
import Testing
@testable import MonitorNet

@Suite struct CertificateNotAfterTests {
    private func selfSignedCert(days: Int, in dir: URL, name: String = "server.crt") throws -> String {
        let cert = dir.appendingPathComponent(name).path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        p.arguments = ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=example-mac.local",
                       "-days", "\(days)", "-keyout", dir.appendingPathComponent("k.pem").path, "-out", cert]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        try #require(p.terminationStatus == 0)
        return cert
    }

    @Test func readsNotAfterFromPEM() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tagpane-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let notAfter = try #require(MonitorServer.certificateNotAfter(certPath: try selfSignedCert(days: 10, in: dir)))
        let days = notAfter.timeIntervalSinceNow / 86_400
        #expect(days > 9.9 && days < 10.1)
    }

    @Test func earliestOfLeafAndCAWins() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tagpane-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let leaf = try selfSignedCert(days: 300, in: dir)
        let ca = try selfSignedCert(days: 5, in: dir, name: "ca.pem")
        let d = try #require(MonitorServer.certificateNotAfter(certPath: leaf, caCertPaths: ["/nonexistent/ca.pem", ca]))
        let days = d.timeIntervalSinceNow / 86_400
        #expect(days > 4.9 && days < 5.1)
        let longCA = try selfSignedCert(days: 900, in: dir, name: "ca2.pem")
        let d2 = try #require(MonitorServer.certificateNotAfter(certPath: leaf, caCertPaths: [longCA]))
        #expect(d2.timeIntervalSinceNow / 86_400 < 301)
    }

    @Test func missingOrInvalidFileGivesNil() {
        #expect(MonitorServer.certificateNotAfter(certPath: "/nonexistent/server.crt") == nil)
    }
}
