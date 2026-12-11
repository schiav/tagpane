import Foundation

/// Why `tagpane-ca.crt` was not exported.
public enum CAExportError: Error, Equatable {
    case notARegularFile
    case tooLarge
    case notACertificate
    case containsPrivateKey
}

/// R-M5 L1/L2: "Exportar CA…" reveals a COPY of the public certificate in a folder of its own, never the TLS
/// folder (which also holds `server.key`). Before copying, the source must be a regular file (no symlink), small,
/// PEM `BEGIN CERTIFICATE`, and without any private key block.
public enum CAExport {
    /// A CA certificate is about 2 KB; anything near this limit is not one.
    public static let maxBytes = 16 * 1024

    /// Rebuilds `exportDirectory` (so no old file stays) and writes the validated copy into it.
    @discardableResult
    public static func export(source: URL, exportDirectory: URL, fileManager: FileManager = .default) throws -> URL {
        let data = try validatedContents(of: source, fileManager: fileManager)
        try? fileManager.removeItem(at: exportDirectory)
        try fileManager.createDirectory(
            at: exportDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let copy = exportDirectory.appendingPathComponent(source.lastPathComponent)
        try data.write(to: copy, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path)
        return copy
    }

    static func validatedContents(of source: URL, fileManager: FileManager) throws -> Data {
        // attributesOfItem does not follow a final symlink: a link reports .typeSymbolicLink.
        let attrs = try fileManager.attributesOfItem(atPath: source.path)
        guard (attrs[.type] as? FileAttributeType) == .typeRegular else { throw CAExportError.notARegularFile }
        if let size = attrs[.size] as? NSNumber, size.intValue > maxBytes { throw CAExportError.tooLarge }
        let data = try Data(contentsOf: source)
        guard data.count <= maxBytes else { throw CAExportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8),
              text.contains("-----BEGIN CERTIFICATE-----") else { throw CAExportError.notACertificate }
        guard !text.contains("PRIVATE KEY") else { throw CAExportError.containsPrivateKey }
        return data
    }
}
