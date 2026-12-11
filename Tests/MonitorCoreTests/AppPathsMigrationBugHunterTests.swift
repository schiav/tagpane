import Foundation
import Testing
@testable import MonitorCore

/// R-M3 (bug-hunter): migration edge cases (D1, D2), fixed in F-RM3.
@Suite struct AppPathsMigrationBugHunterTests {
    private func tmpHome() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("rm3-\(UUID().uuidString)", isDirectory: true)
    }
    private func makeLegacy(_ p: AppPaths, files: [String]) throws {
        let fm = FileManager.default
        let legacy = try #require(p.legacyDataDirectory)
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        for f in files { try Data("x".utf8).write(to: legacy.appendingPathComponent(f)) }
    }

    /// create-ca.sh / create-server-cert.sh write into <new dir>/ca and <new dir>/tls BEFORE the first
    /// launch of the renamed app (plan 3.6 flow), which makes the "new dir exists" guard skip the migration.
    @Test func migratesEvenWhenScriptsAlreadyCreatedTheNewDirectory() throws {
        let home = tmpHome(); defer { try? FileManager.default.removeItem(at: home) }
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: "Tagpane", home: home)
        try makeLegacy(p, files: ["paired-devices.json"])
        try FileManager.default.createDirectory(at: p.dataDirectory.appendingPathComponent("ca"), withIntermediateDirectories: true)
        let migrated = try p.migrateLegacyData()
        #expect(migrated)
        #expect(FileManager.default.fileExists(atPath: p.dataDirectory.appendingPathComponent("paired-devices.json").path))
        #expect(FileManager.default.fileExists(atPath: p.dataDirectory.appendingPathComponent("ca").path))
    }

    /// A copy that fails halfway leaves a partial new directory, so the next launch never retries.
    @Test func failedCopyDoesNotLeaveAPartialDirectoryThatBlocksRetry() throws {
        let home = tmpHome(); defer { chmod(home.path, 0o700); try? FileManager.default.removeItem(at: home) }
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: "Tagpane", home: home)
        try makeLegacy(p, files: ["a.json", "z-unreadable.json"])
        let legacy = try #require(p.legacyDataDirectory)
        chmod(legacy.appendingPathComponent("z-unreadable.json").path, 0o000)
        defer { chmod(legacy.appendingPathComponent("z-unreadable.json").path, 0o600) }
        _ = try? p.migrateLegacyData()
        #expect(!FileManager.default.fileExists(atPath: p.dataDirectory.path))
        #expect(!FileManager.default.fileExists(atPath: p.dataDirectory.path + ".migrating"))
        // Next attempt succeeds once the file is readable again.
        chmod(legacy.appendingPathComponent("z-unreadable.json").path, 0o600)
        #expect(try p.migrateLegacyData())
        #expect(FileManager.default.fileExists(atPath: p.dataDirectory.appendingPathComponent("z-unreadable.json").path))
    }

    @Test func doesNotOverwriteAndMergesNestedMissing() throws {
        let fm = FileManager.default
        let home = tmpHome(); defer { try? fm.removeItem(at: home) }
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: "Tagpane", home: home)
        let legacy = try #require(p.legacyDataDirectory)
        try fm.createDirectory(at: legacy.appendingPathComponent("tls"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.appendingPathComponent("tls/server.crt"))
        try Data("oldkey".utf8).write(to: legacy.appendingPathComponent("tls/server.key"))
        try fm.createDirectory(at: p.tlsDirectory, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: p.tlsDirectory.appendingPathComponent("server.crt"))
        #expect(try p.migrateLegacyData())
        #expect(try Data(contentsOf: p.tlsDirectory.appendingPathComponent("server.crt")) == Data("new".utf8))
        #expect(try Data(contentsOf: p.tlsDirectory.appendingPathComponent("server.key")) == Data("oldkey".utf8))
        #expect(try p.migrateLegacyData() == false)   // marker: runs once
    }

    @Test func stalePartialStagingIsDiscardedAndStagingIs0700() throws {
        let fm = FileManager.default
        let home = tmpHome(); defer { try? fm.removeItem(at: home) }
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: "Tagpane", home: home)
        try makeLegacy(p, files: ["a.json"])
        let staging = URL(fileURLWithPath: p.dataDirectory.path + ".migrating")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("junk".utf8).write(to: staging.appendingPathComponent("junk"))
        #expect(try p.migrateLegacyData())
        #expect(!fm.fileExists(atPath: staging.path))
        #expect(!fm.fileExists(atPath: p.dataDirectory.appendingPathComponent("junk").path))
        let mode = try #require(fm.attributesOfItem(atPath: p.dataDirectory.path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue == 0o700)
    }

    @Test func symlinkedLegacyDirectoryIsNotFollowed() throws {
        let fm = FileManager.default
        let home = tmpHome(); defer { try? fm.removeItem(at: home) }
        let p = AppPaths(bundleID: AppPaths.defaultBundleID, appName: "Tagpane", home: home)
        let legacy = try #require(p.legacyDataDirectory)
        let target = home.appendingPathComponent("elsewhere", isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: target.appendingPathComponent("s"))
        try fm.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: legacy, withDestinationURL: target)
        #expect(try p.migrateLegacyData() == false)
        #expect(!fm.fileExists(atPath: p.dataDirectory.path))
    }
}
