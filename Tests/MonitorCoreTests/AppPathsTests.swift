import Foundation
import Testing
@testable import MonitorCore

@Suite struct AppPathsTests {
    private func tmpDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("apppaths-\(UUID().uuidString)", isDirectory: true)
    }
    private func perms(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1
    }

    @Test func resolvesStandardLocationsUnderHome() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let p = AppPaths(bundleID: "com.example.app", appName: "Example", home: home)
        #expect(p.dataDirectory.path == "/Users/someone/Library/Application Support/com.example.app")
        #expect(p.logsDirectory.path == "/Users/someone/Library/Logs/Example")
        #expect(p.tlsDirectory.path == "/Users/someone/Library/Application Support/com.example.app/tls")
        #expect(p.appLog.lastPathComponent == "app.jsonl")
        #expect(p.sessionLog.lastPathComponent == "session.jsonl")
        #expect(p.mediaLog.lastPathComponent == "media.jsonl")
        #expect(p.appLog.deletingLastPathComponent() == p.logsDirectory)
    }

    @Test func dataDirOverrideMovesDataAndLogs() {
        let dir = URL(fileURLWithPath: "/tmp/dev-data", isDirectory: true)
        let p = AppPaths(bundleID: "a.b", appName: "X", home: URL(fileURLWithPath: "/h"), dataDirOverride: dir)
        #expect(p.dataDirectory.path == "/tmp/dev-data")
        #expect(p.tlsDirectory.path == "/tmp/dev-data/tls")
        #expect(p.logsDirectory.path == "/tmp/dev-data/logs")
    }

    @Test func parsesDataDirArgument() {
        #expect(AppPaths.dataDirOverride(arguments: ["app", "--data-dir", "/tmp/x"])?.path == "/tmp/x")
        #expect(AppPaths.dataDirOverride(arguments: ["app", "--data-dir=/tmp/y"])?.path == "/tmp/y")
        #expect(AppPaths.dataDirOverride(arguments: ["app", "--data-dir"]) == nil)
        #expect(AppPaths.dataDirOverride(arguments: ["app"]) == nil)
    }

    @Test func prepareCreatesDirectoriesWith0700() throws {
        let root = tmpDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let p = AppPaths(bundleID: "a.b", appName: "X", home: root)
        try p.prepare()
        #expect(try perms(p.dataDirectory) == 0o700)
        #expect(try perms(p.logsDirectory) == 0o700)
    }

}

@Suite struct LogRotationTests {
    private func tmpFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("logrot-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("app.jsonl")
    }
    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @Test func defaultIsFiveMegabytesTimesThreeFiles() {
        #expect(LogRotation.standard.maxBytes == 5 * 1024 * 1024)
        #expect(LogRotation.standard.fileCount == 3)
    }

    @Test func rotatesWhenNextLineWouldExceedLimitAndKeepsOnlyNewestFiles() throws {
        let file = tmpFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rot = LogRotation(maxBytes: 10, fileCount: 3)
        for n in 1...5 { try StartupLog.append(line: Data("line-\(n)\n".utf8), to: file, rotation: rot) }
        // each line is 7 bytes: only one fits per file.
        #expect(text(file) == "line-5\n")
        #expect(text(URL(fileURLWithPath: file.path + ".1")) == "line-4\n")
        #expect(text(URL(fileURLWithPath: file.path + ".2")) == "line-3\n")
        #expect(text(URL(fileURLWithPath: file.path + ".3")) == nil)
    }

    @Test func doesNotRotateBelowLimit() throws {
        let file = tmpFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rot = LogRotation(maxBytes: 100, fileCount: 3)
        try StartupLog.append(line: Data("a\n".utf8), to: file, rotation: rot)
        try StartupLog.append(line: Data("b\n".utf8), to: file, rotation: rot)
        #expect(text(file) == "a\nb\n")
        #expect(!FileManager.default.fileExists(atPath: file.path + ".1"))
    }

    @Test func rotatedAndNewFilesAre0600() throws {
        let file = tmpFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rot = LogRotation(maxBytes: 5, fileCount: 3)
        try StartupLog.append(line: Data("aaaa\n".utf8), to: file, rotation: rot)
        try StartupLog.append(line: Data("bbbb\n".utf8), to: file, rotation: rot)
        for path in [file.path, file.path + ".1"] {
            let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
        }
    }
}

/// R-M2 F2.
@Suite struct AppPathsReviewTests {
    @Test func dataDirOverrideDoesNotChmodExistingDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rm2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        chmod(root.path, 0o755)
        let p = AppPaths(bundleID: "a.b", appName: "X", home: root, dataDirOverride: root)
        try p.prepare()
        func mode(_ u: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.posixPermissions] as? Int) ?? -1 }
        #expect(mode(root) == 0o755)
        #expect(mode(p.logsDirectory) == 0o700)
    }

    private func tmpDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("apppaths-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func defaultsUseTagpaneIdentity() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: AppPaths.defaultAppName, home: home)
        #expect(p.dataDirectory.path == "/Users/someone/Library/Application Support/com.schiav.tagpane")
        #expect(p.logsDirectory.path == "/Users/someone/Library/Logs/Tagpane")
        #expect(p.legacyDataDirectory?.path == "/Users/someone/Library/Application Support/com.schiav.ipadminimonitor")
    }

    @Test func migrationCopiesLegacyDataAndKeepsOriginal() throws {
        let home = tmpDir(); defer { try? FileManager.default.removeItem(at: home) }
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: AppPaths.defaultAppName, home: home)
        let legacy = try #require(p.legacyDataDirectory)
        try FileManager.default.createDirectory(at: legacy.appendingPathComponent("tls"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: legacy.appendingPathComponent("tls/server.crt"))
        #expect(try p.migrateLegacyData())
        #expect(try Data(contentsOf: p.tlsDirectory.appendingPathComponent("server.crt")) == Data("x".utf8))
        #expect(FileManager.default.fileExists(atPath: legacy.appendingPathComponent("tls/server.crt").path))
    }

    @Test func migrationSkipsWhenMigratedOrNoLegacyOrOverride() throws {
        let home = tmpDir(); defer { try? FileManager.default.removeItem(at: home) }
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: AppPaths.defaultAppName, home: home)
        #expect(try p.migrateLegacyData() == false)  // no legacy data
        let legacy = try #require(p.legacyDataDirectory)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.appendingPathComponent("f"))
        try FileManager.default.createDirectory(at: p.dataDirectory, withIntermediateDirectories: true)
        try Data().write(to: p.dataDirectory.appendingPathComponent(".migrated-from-legacy"))
        #expect(try p.migrateLegacyData() == false)  // already migrated (marker)
        #expect(!FileManager.default.fileExists(atPath: p.dataDirectory.appendingPathComponent("f").path))
        let o = AppPaths(bundleID: "a.b", appName: "X", home: home, dataDirOverride: home.appendingPathComponent("d"))
        #expect(o.legacyDataDirectory == nil)
        #expect(try o.migrateLegacyData() == false)
    }
}
