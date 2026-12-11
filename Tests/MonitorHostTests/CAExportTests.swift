import Foundation
import Testing
@testable import MonitorHost

@Suite struct CAExportTests {
    private let pem = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"

    private func sandbox() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("caexport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func copiesOnlyTheCertificateToItsOwnFolder() throws {
        let root = try sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let tls = root.appendingPathComponent("tls"); try FileManager.default.createDirectory(at: tls, withIntermediateDirectories: true)
        let src = tls.appendingPathComponent("tagpane-ca.crt"); try pem.write(to: src, atomically: true, encoding: .utf8)
        try "KEY".write(to: tls.appendingPathComponent("server.key"), atomically: true, encoding: .utf8)
        let out = root.appendingPathComponent("export")
        let copy = try CAExport.export(source: src, exportDirectory: out)
        #expect(copy.deletingLastPathComponent().standardizedFileURL == out.standardizedFileURL)
        #expect(copy.deletingLastPathComponent() != tls)
        #expect(try String(contentsOf: copy, encoding: .utf8) == pem)
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == ["tagpane-ca.crt"])
    }

    @Test func recreatesTheFolderEveryTime() throws {
        let root = try sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("tagpane-ca.crt"); try pem.write(to: src, atomically: true, encoding: .utf8)
        let out = root.appendingPathComponent("export"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try "old".write(to: out.appendingPathComponent("stale.txt"), atomically: true, encoding: .utf8)
        try CAExport.export(source: src, exportDirectory: out)
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == ["tagpane-ca.crt"])
    }

    @Test func refusesASymlink() throws {
        let root = try sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appendingPathComponent("real.crt"); try pem.write(to: real, atomically: true, encoding: .utf8)
        let link = root.appendingPathComponent("tagpane-ca.crt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(throws: CAExportError.notARegularFile) { try CAExport.export(source: link, exportDirectory: root.appendingPathComponent("o")) }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("o").path))
    }

    @Test func refusesWrongContentAndOversize() throws {
        let root = try sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("tagpane-ca.crt"); let out = root.appendingPathComponent("o")
        try "hello".write(to: src, atomically: true, encoding: .utf8)
        #expect(throws: CAExportError.notACertificate) { try CAExport.export(source: src, exportDirectory: out) }
        try (pem + "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n").write(to: src, atomically: true, encoding: .utf8)
        #expect(throws: CAExportError.containsPrivateKey) { try CAExport.export(source: src, exportDirectory: out) }
        try (pem + String(repeating: "A", count: CAExport.maxBytes)).write(to: src, atomically: true, encoding: .utf8)
        #expect(throws: CAExportError.tooLarge) { try CAExport.export(source: src, exportDirectory: out) }
        #expect(throws: (any Error).self) { try CAExport.export(source: root.appendingPathComponent("missing"), exportDirectory: out) }
    }
}
