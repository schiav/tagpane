import AppKit
import MonitorCore
import MonitorMedia
import os
import ScreenCaptureKit

extension AppDelegate {
    /// Folder beside the .app; outside an .app, the current directory (receiver).
    static var baseDir: URL {
        let bundle = Bundle.main.bundleURL
        return bundle.pathExtension == "app" ? bundle.deletingLastPathComponent() : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    /// Bundle ID / app name; `--data-dir` overrides the location.
    static let paths = AppPaths(
        bundleID: Bundle.main.bundleIdentifier ?? AppPaths.defaultBundleID, appName: AppPaths.defaultAppName,
        home: FileManager.default.homeDirectoryForCurrentUser,
        dataDirOverride: AppPaths.dataDirOverride(arguments: CommandLine.arguments))

    private nonisolated static func reportLogFailure(_ file: URL, _ error: any Error) {
        let msg = "falha ao gravar log de arranque em \(file.path): \(error)"
        Logger(subsystem: AppPaths.defaultBundleID, category: "startup").error("\(msg, privacy: .public)")
        FileHandle.standardError.write(Data((msg + "\n").utf8))
    }

    /// S04: testa a permissão de Gravação de Tela com `SCShareableContent.current` (sem capturar frames)
    /// e grava o resultado em `app.jsonl`. Sem permissão o resultado é `denied` (esperado).
    static func logScreenRecordingProbe() {
        let file = paths.appLog
        Task.detached(priority: .utility) {
            let result: Result<Int, any Error>
            do {
                result = .success(try await SCShareableContent.current.displays.count)
            } catch {
                result = .failure(error)
            }
            do {
                try StartupLog.append(line: ScreenRecordingProbe.reportLine(now: Date(), result: result), to: file)
            } catch {
                reportLogFailure(file, error)
            }
        }
    }

    /// Grava versão do WebRTC e codecs do encoder em `app.jsonl`.
    /// Falhas vão para o os.Logger e stderr.
    static func logWebRTCStartup() {
        let file = paths.appLog
        Task.detached(priority: .utility) {
            let line = WebRTCFactory.startupReportLine()
            do {
                try StartupLog.append(line: line, to: file)
            } catch {
                reportLogFailure(file, error)
            }
        }
    }
}
