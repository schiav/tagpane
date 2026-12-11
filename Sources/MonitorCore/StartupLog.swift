import Darwin
import Foundation

/// Size-based log rotation: `file`, `file.1`, ... `file.<fileCount-1>`; the oldest is dropped.
public struct LogRotation: Sendable, Equatable {
    public var maxBytes: Int
    public var fileCount: Int
    public init(maxBytes: Int, fileCount: Int) {
        self.maxBytes = maxBytes
        self.fileCount = max(1, fileCount)
    }
    /// 5 MB × 3 files.
    public static let standard = LogRotation(maxBytes: 5 * 1024 * 1024, fileCount: 3)
}

/// Escrita do log de arranque (JSONL). Falhas sobem como erro; quem chama decide como reportar.
public enum StartupLog {
    /// Serializes rotate + append inside the process (several queues may share one file).
    private static let lock = NSLock()

    /// Renames `file` -> `file.1` -> `file.2` ..., dropping the oldest, when appending `incoming` bytes would pass the limit.
    private static func rotateIfNeeded(file: URL, incoming: Int, rotation: LogRotation) {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size > 0, size + incoming > rotation.maxBytes else { return }
        func name(_ i: Int) -> String { i == 0 ? file.path : "\(file.path).\(i)" }
        try? fm.removeItem(atPath: name(rotation.fileCount - 1))
        if rotation.fileCount > 1 {
            for i in stride(from: rotation.fileCount - 2, through: 0, by: -1) {
                try? fm.moveItem(atPath: name(i), toPath: name(i + 1))
            }
        }
    }

    /// Anexa `line` ao final de `file`, criando o diretório pai e o arquivo se preciso.
    /// `O_APPEND` + uma única `write(2)`: o kernel posiciona e grava no fim de forma atômica, então
    /// escritores concorrentes (threads ou processos) não se pisam (RC-I3).
    public static func append(line: Data, to file: URL, rotation: LogRotation = .standard) throws {
        lock.lock()
        defer { lock.unlock() }
        // F-RD: logs só do dono (diretório 0700, arquivo 0600). `chmod` também no que já existia com 0755/0644.
        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(dir.path, 0o700)
        rotateIfNeeded(file: file, incoming: line.count, rotation: rotation)
        let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        fchmod(fd, 0o600)
        try line.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, !raw.isEmpty else { return }
            let written = write(fd, base, raw.count)
            if written < 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            // Escrita parcial (disco cheio, p. ex.): nunca finge sucesso.
            if written != raw.count { throw POSIXError(.ENOSPC) }
        }
    }
}
