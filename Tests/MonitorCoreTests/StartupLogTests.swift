import Foundation
import Testing
@testable import MonitorCore

@Suite struct StartupLogTests {
    private func tmpDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("startuplog-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func createsDirectoryAndAppendsLines() throws {
        let dir = tmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a/b/app.jsonl")
        try StartupLog.append(line: Data("um\n".utf8), to: file)
        try StartupLog.append(line: Data("dois\n".utf8), to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "um\ndois\n")
    }

    @Test func throwsWhenDirectoryCannotBeCreated() throws {
        let dir = tmpDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Um arquivo comum no lugar do diretório pai: createDirectory tem de falhar.
        let blocker = dir.appendingPathComponent("blocker")
        try Data("x".utf8).write(to: blocker)
        #expect(throws: (any Error).self) {
            try StartupLog.append(line: Data("x\n".utf8), to: blocker.appendingPathComponent("sub/app.jsonl"))
        }
    }

    @Test func throwsWhenFileIsNotWritable() throws {
        guard getuid() != 0 else { return }
        let dir = tmpDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("ro.jsonl")
        try Data("a\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(throws: (any Error).self) {
            try StartupLog.append(line: Data("b\n".utf8), to: file)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "a\n")
    }
}
