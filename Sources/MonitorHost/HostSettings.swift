import Foundation
import MonitorCore
import MonitorNet

/// Onde o servidor sobe e de onde lê o certificado e o receptor. O IP vem de `standard` (descoberto em
/// tempo de execução) ou de `--host`; porta 8443 e TLS em `paths.tlsDirectory`. O receptor vem do bundle.
public struct HostSettings: Sendable {
    public var host: String
    public var port: Int
    public var tlsDirectory: URL
    public var receiverDirectory: URL
    public var logFile: URL
    /// S08b: resumo seguro do SDP, fmtp, stats a cada 5 s e estados (nunca SDP inteiro, IP, PIN ou ice-pwd).
    public var mediaLogFile: URL
    /// P17: `app.jsonl`; recebe `server_started` / `server_start_failed` (sem o IP).
    public var appLogFile: URL
    /// Preenchido quando não há IP de LAN; `start()` falha com ele antes de qualquer bind.
    public var hostIssue: ServerStartIssue?
    /// `--host` override: the address never follows network changes (P29b).
    public var hostIsFixed: Bool
    /// `devices.json`; nil keeps the remembered devices in memory only (tests, `monitor-serve`).
    public var devicesFile: URL?

    public init(
        host: String, port: Int = 8443, tlsDirectory: URL, receiverDirectory: URL,
        logFile: URL, mediaLogFile: URL, appLogFile: URL, hostIssue: ServerStartIssue? = nil,
        hostIsFixed: Bool = false, devicesFile: URL? = nil
    ) {
        self.hostIsFixed = hostIsFixed
        self.devicesFile = devicesFile
        self.host = host
        self.port = port
        self.tlsDirectory = tlsDirectory
        self.receiverDirectory = receiverDirectory
        self.logFile = logFile
        self.mediaLogFile = mediaLogFile
        self.appLogFile = appLogFile
        self.hostIssue = hostIssue
    }

    /// `baseDir`: folder holding the .app (repo root in the spike) or, outside an .app, the current directory.
    /// Data and logs come from `paths`; TLS is always `paths.tlsDirectory` (created by `Scripts/setup-tls.sh`); without a certificate the start fails with the TLS issue.
    /// `hostOverride` (`--host`) vence a descoberta; é validado como IP de LAN em `start()`.
    public static func standard(
        baseDir: URL, paths: AppPaths, bundle: Bundle = .main, hostOverride: String? = nil,
        discoverHost: () throws -> String = { try LANDiscovery.discover() }
    ) -> HostSettings {
        let bundled = bundle.resourceURL?.appendingPathComponent("receiver", isDirectory: true)
        let receiver = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            ?? baseDir.appendingPathComponent("Resources/receiver", isDirectory: true)
        var host = hostOverride ?? ""
        var issue: ServerStartIssue?
        if hostOverride == nil {
            do { host = try discoverHost() } catch { issue = .noLocalNetwork }
        }
        return HostSettings(
            host: host,
            tlsDirectory: paths.tlsDirectory,
            receiverDirectory: receiver,
            logFile: paths.sessionLog,
            mediaLogFile: paths.mediaLog,
            appLogFile: paths.appLog,
            hostIssue: issue,
            hostIsFixed: hostOverride != nil,
            devicesFile: paths.devicesFile)
    }
}
