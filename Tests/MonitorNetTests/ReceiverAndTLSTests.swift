import CryptoKit
import Foundation
import NIOSSL
import Testing
@testable import MonitorNet

@Suite struct ReceiverResourcesTests {
    /// RECEIVER_ORIGIN.txt: linhas "<sha256>  <arquivo>" e "commit: <hash>".
    func parseOrigin() throws -> (commit: String, hashes: [String: String]) {
        let text = try String(contentsOf: receiverDirectory.appendingPathComponent("RECEIVER_ORIGIN.txt"), encoding: .utf8)
        var commit = ""
        var hashes: [String: String] = [:]
        for line in text.split(separator: "\n") {
            if line.hasPrefix("commit: ") {
                commit = String(line.dropFirst(8))
            } else if !line.hasPrefix("#"), let r = line.range(of: "  ") {
                hashes[String(line[r.upperBound...])] = String(line[..<r.lowerBound])
            }
        }
        return (commit, hashes)
    }

    static let receiverFiles = [
        "index.html", "css/tokens.css", "css/style.css", "js/protocol.js", "js/storage.js", "js/connection.js", "js/media.js", "js/i18n.js", "js/ui.js", "js/touch.js", "js/main.js",
        "icons/apple-touch-icon-152.png", "icons/apple-touch-icon-167.png", "icons/startup-portrait.png", "icons/startup-landscape.png",
    ]

    @Test func originRecordsPOCCommit() throws {
        let o = try parseOrigin()
        #expect(o.commit.hasPrefix("c57e71d"))
        #expect(Set(o.hashes.keys) == Set(Self.receiverFiles))
    }

    @Test(arguments: Self.receiverFiles)
    func sha256MatchesOrigin(file: String) throws {
        let data = try Data(contentsOf: receiverDirectory.appendingPathComponent(file))
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(digest == (try parseOrigin()).hashes[file])
    }

    @Test func routeTableLoadsExactlyTheFixedFilesPlusHealthz() throws {
        let t = try RouteTable(receiverDirectory: receiverDirectory)
        #expect(Set(t.paths) == ["/", "/css/tokens.css", "/css/style.css", "/js/protocol.js", "/js/storage.js", "/js/connection.js", "/js/media.js", "/js/i18n.js", "/js/ui.js", "/js/touch.js", "/js/main.js", "/icons/apple-touch-icon-152.png", "/icons/apple-touch-icon-167.png", "/icons/startup-portrait.png", "/icons/startup-landscape.png", "/healthz"])
        let r = t.respond(method: .GET, uri: "/js/main.js", host: testHostHeader, identity: testIdentity)
        let disk = try Data(contentsOf: receiverDirectory.appendingPathComponent("js/main.js"))
        #expect(Data(r.body) == disk)
    }

    /// Todo `src`/`href` do index.html tem rota, e a página não usa script nem estilo inline (CSP).
    @Test func indexReferencesOnlyServedFilesAndNoInlineCode() throws {
        let html = try String(contentsOf: receiverDirectory.appendingPathComponent("index.html"), encoding: .utf8)
        let t = try RouteTable(receiverDirectory: receiverDirectory)
        var refs: [String] = []
        for attr in ["src=\"", "href=\""] {
            var rest = Substring(html)
            while let r = rest.range(of: attr) {
                rest = rest[r.upperBound...]
                if let end = rest.firstIndex(of: "\"") { refs.append(String(rest[..<end])) }
            }
        }
        #expect(refs.count >= 8)
        for ref in refs { #expect(t.paths.contains(ref), "sem rota: \(ref)") }
        #expect(!html.contains("style=\""))
        #expect(!html.contains("<style"))
        #expect(!html.contains("onclick="))
        for tag in html.components(separatedBy: "<script").dropFirst() {
            #expect(tag.hasPrefix(" src=\""), "script inline")
        }
    }

    @Test func missingReceiverFileFailsToLoad() {
        #expect(throws: (any Error).self) {
            try RouteTable(receiverDirectory: URL(fileURLWithPath: "/nonexistent-dir"))
        }
    }
}

@Suite struct TLSConfigTests {
    @Test func minimumTLSVersionIs12() {
        #expect(MonitorServer.minimumTLSVersion == .tlsv12)
    }

    /// Só roda se o certificado real do S10 existir (.local/ não vai para o git). Não imprime a chave.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: localTLS("server.key"))))
    func serverConfigurationUsesTLS12Minimum() throws {
        let cfg = try MonitorServer.tlsConfiguration(certPath: localTLS("server.crt"), keyPath: localTLS("server.key"))
        #expect(cfg.minimumTLSVersion == .tlsv12)
        #expect(cfg.applicationProtocols == ["http/1.1"])
    }

    @Test func missingCertFails() {
        #expect(throws: (any Error).self) {
            try MonitorServer.tlsConfiguration(certPath: "/nonexistent.crt", keyPath: "/nonexistent.key")
        }
    }
}

/// Opt-in: `TAGPANE_TEST_TLS_DIR` aponta para um diretório com `server.crt` + `server.key`; sem ela os testes que
/// precisam de certificado real são pulados.
func localTLS(_ name: String) -> String {
    guard let dir = ProcessInfo.processInfo.environment["TAGPANE_TEST_TLS_DIR"], !dir.isEmpty else { return "/nonexistent-tls/\(name)" }
    return URL(fileURLWithPath: dir).appendingPathComponent(name).path
}
