import Darwin
import Foundation
import MonitorCore

/// Persists the `DeviceRegistry` as `devices.json` (plan §3.3, D-P3): mode 0600, atomic write
/// (temp file in the same directory + `rename(2)`). The file holds only token hashes.
/// A missing file is an empty registry; a corrupt one is moved aside, reported through `warn`
/// and also yields an empty registry (never a crash).
public struct DeviceStore: Sendable {
    public typealias Warn = @Sendable (String) -> Void

    public let file: URL
    private let warn: Warn

    public init(
        file: URL,
        warn: @escaping Warn = { FileHandle.standardError.write(Data("aviso: \($0)\n".utf8)) }
    ) {
        self.file = file
        self.warn = warn
    }

    public func load() -> DeviceRegistry {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return DeviceRegistry()
        } catch {
            warn("não foi possível ler \(file.lastPathComponent): \(error.localizedDescription); usando registro vazio")
            return DeviceRegistry()
        }
        do {
            let registry = try JSONDecoder().decode(DeviceRegistry.self, from: data)
            // F-RM4/S3: an existing file with looser permissions is tightened on load.
            var st = stat()
            if stat(file.path, &st) == 0, st.st_mode & 0o777 != 0o600 { chmod(file.path, 0o600) }
            return registry
        } catch {
            // Random suffix: two events in the same second must not collide (F-RM4/S3).
            let suffix = UUID().uuidString.prefix(8).lowercased()
            let backup = file.deletingLastPathComponent()
                .appendingPathComponent("\(file.lastPathComponent).corrupt-\(Int(Date().timeIntervalSince1970))-\(suffix)")
            let moved = (try? FileManager.default.moveItem(at: file, to: backup)) != nil
            warn("\(file.lastPathComponent) inválido (\(moved ? "movido para \(backup.lastPathComponent)" : "mantido no lugar")); usando registro vazio")
            return DeviceRegistry()
        }
    }

    public func save(_ registry: DeviceRegistry) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(registry)

        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let tmp = dir.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var committed = false
        defer { if !committed { unlink(tmp.path) } }
        do {
            defer { close(fd) }
            fchmod(fd, 0o600)
            try data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    offset += n
                }
            }
            if fsync(fd) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        guard rename(tmp.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        committed = true
    }
}
