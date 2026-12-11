import Foundation
import Testing
import MonitorCore
@testable import MonitorHost

private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("devstore-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private final class Warnings: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

private func mode(_ url: URL) -> Int {
    ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int) ?? -1
}

@Suite struct DeviceStoreTests {
    @Test func missingFileYieldsEmptyRegistryWithoutWarning() {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = Warnings()
        let store = DeviceStore(file: dir.appendingPathComponent("devices.json"), warn: w.add)
        #expect(store.load().list.isEmpty)
        #expect(w.all.isEmpty)
    }

    @Test func saveThenLoadRoundTripsAndFileIs0600() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        let store = DeviceStore(file: file, warn: { _ in })
        var reg = DeviceRegistry()
        let cred = try reg.issue(label: "Tablet", ip: "192.0.2.10").get()
        try store.save(reg)
        #expect(mode(file) == 0o600)
        let loaded = store.load()
        #expect(loaded.list == reg.list)
        #expect((try? loaded.verify(deviceId: cred.deviceId, token: cred.token.reveal()).get()) != nil)
    }

    @Test func fileDoesNotContainTheToken() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        var reg = DeviceRegistry()
        let cred = try reg.issue(label: "Tablet", ip: "192.0.2.10").get()
        try DeviceStore(file: file, warn: { _ in }).save(reg)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains(cred.token.reveal()))
    }

    @Test func overwriteTightensLoosePermissionsAndLeavesNoTempFiles() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        try Data("{}".utf8).write(to: file)
        chmod(file.path, 0o644)
        try DeviceStore(file: file, warn: { _ in }).save(DeviceRegistry())
        #expect(mode(file) == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["devices.json"])
    }

    @Test func createsMissingParentDirectoryWith0700() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let sub = dir.appendingPathComponent("data", isDirectory: true)
        let file = sub.appendingPathComponent("devices.json")
        try DeviceStore(file: file, warn: { _ in }).save(DeviceRegistry())
        #expect(mode(sub) == 0o700)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: ["not json", "", "{\"version\":99,\"devices\":[]}", "{\"version\":1}"])
    func corruptFileYieldsEmptyRegistryAndWarns(content: String) throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        try Data(content.utf8).write(to: file)
        let w = Warnings()
        let loaded = DeviceStore(file: file, warn: w.add).load()
        #expect(loaded.list.isEmpty)
        #expect(w.all.count == 1)
    }

    @Test func corruptFileIsKeptAsBackupSoItIsNotSilentlyOverwritten() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        try Data("garbage".utf8).write(to: file)
        let store = DeviceStore(file: file, warn: { _ in })
        _ = store.load()
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("devices.json.corrupt") })
    }

    @Test func unreadablePathWarnsAndYieldsEmpty() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)  // a directory, not a file
        let w = Warnings()
        #expect(DeviceStore(file: file, warn: w.add).load().list.isEmpty)
        #expect(w.all.count == 1)
    }

    /// F-RM4/S3: two corrupt files in the same second must not collide on the backup name.
    @Test func twoCorruptionsInTheSameSecondKeepBothBackups() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        let w = Warnings()
        let store = DeviceStore(file: file, warn: w.add)
        for text in ["garbage one", "garbage two"] {
            try Data(text.utf8).write(to: file)
            _ = store.load()
        }
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("devices.json.corrupt") }
        #expect(backups.count == 2)
        #expect(w.all.allSatisfy { $0.contains("movido para") })
    }

    /// F-RM4/S3: an existing file with open permissions is tightened when loaded.
    @Test func loadTightensPermissionsOfAnExistingFile() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        try DeviceStore(file: file, warn: { _ in }).save(DeviceRegistry())
        chmod(file.path, 0o644)
        _ = DeviceStore(file: file, warn: { _ in }).load()
        #expect(mode(file) == 0o600)
    }
}
