import Foundation

/// Where the app keeps its data and logs. Pure resolution (no I/O) except `prepare()` and
/// Bundle ID and app name are parameters so the rename stays a one-line change.
///
/// - Data: `~/Library/Application Support/<bundle-id>/` (`tls/`, ...), directories 0700.
/// - Logs: `~/Library/Logs/<AppName>/` (`app.jsonl`, `session.jsonl`, `media.jsonl`), files 0600.
/// - Known limitation: log rotation is process-local; two processes (app + `monitor-serve`) sharing one
///   `--data-dir` could rotate the same file concurrently.
/// - `--data-dir <path>` overrides both: data in `<path>`, logs in `<path>/logs`.
public struct AppPaths: Sendable, Equatable {
    public let dataDirectory: URL
    public let logsDirectory: URL
    /// Previous data directory (`com.schiav.ipadminimonitor`); nil with `--data-dir`.
    public let legacyDataDirectory: URL?
    private let isOverride: Bool

    public static let defaultBundleID = "com.schiav.tagpane"
    public static let defaultAppName = "Tagpane"
    public static let legacyBundleID = "com.schiav.ipadminimonitor"

    public init(bundleID: String, appName: String, home: URL, dataDirOverride: URL? = nil) {
        isOverride = dataDirOverride != nil
        legacyDataDirectory = dataDirOverride == nil
            ? home.appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent(Self.legacyBundleID, isDirectory: true)
            : nil
        if let override = dataDirOverride {
            dataDirectory = override
            logsDirectory = override.appendingPathComponent("logs", isDirectory: true)
        } else {
            let library = home.appendingPathComponent("Library", isDirectory: true)
            dataDirectory = library.appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent(bundleID, isDirectory: true)
            logsDirectory = library.appendingPathComponent("Logs", isDirectory: true)
                .appendingPathComponent(appName, isDirectory: true)
        }
    }

    /// Remembered devices (token hashes only), mode 0600.
    public var devicesFile: URL { dataDirectory.appendingPathComponent("devices.json") }
    /// Identity of the screen used as the iPad monitor, mode 0600.
    public var monitorFile: URL { dataDirectory.appendingPathComponent("monitor.json") }
    public var tlsDirectory: URL { dataDirectory.appendingPathComponent("tls", isDirectory: true) }
    /// Startup, WebRTC and screen-recording probe lines (replaces the spike's `s03`/`s04` files).
    public var appLog: URL { logsDirectory.appendingPathComponent("app.jsonl") }
    public var sessionLog: URL { logsDirectory.appendingPathComponent("session.jsonl") }
    public var mediaLog: URL { logsDirectory.appendingPathComponent("media.jsonl") }

    /// Value of `--data-dir <path>` or `--data-dir=<path>`; nil when absent or without a value.
    public static func dataDirOverride(arguments: [String]) -> URL? {
        for (i, arg) in arguments.enumerated() {
            if arg == "--data-dir", i + 1 < arguments.count {
                return URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
            }
            if arg.hasPrefix("--data-dir="), arg.count > "--data-dir=".count {
                return URL(fileURLWithPath: String(arg.dropFirst("--data-dir=".count)), isDirectory: true)
            }
        }
        return nil
    }

    /// Creates the data and logs directories with mode 0700 (also tightens existing ones).
    /// With `--data-dir`, a data directory that already exists is not ours and keeps its mode;
    /// only what the app creates (`logs`, or the directory itself when new) is set to 0700.
    public func prepare() throws {
        let fm = FileManager.default
        let dataExisted = fm.fileExists(atPath: dataDirectory.path)
        for dir in [dataDirectory, logsDirectory] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if dir == dataDirectory && isOverride && dataExisted { continue }
            chmod(dir.path, 0o700)
        }
    }

    /// First run after the bundle ID rename: copies (never moves) the legacy data directory into the
    /// new one. Does nothing with `--data-dir`, without legacy data, when the legacy path is a symlink
    /// (never followed), or once the marker `.migrated-from-legacy` exists in the new directory.
    ///
    /// The copy goes to `<new>.migrating` (0700; a partial one from an earlier attempt is discarded first).
    /// If the new directory does not exist, the staging directory is renamed into place (atomic). If it
    /// already exists (the scripts create `ca/` and `tls/` before the first launch), only what is missing
    /// is moved in, recursively, and nothing is overwritten. On failure the staging directory is removed.
    /// Returns true when something was migrated. Call before `prepare()`.
    @discardableResult
    public func migrateLegacyData(fileManager fm: FileManager = .default) throws -> Bool {
        guard let legacy = legacyDataDirectory, legacy != dataDirectory,
              let type = (try? fm.attributesOfItem(atPath: legacy.path))?[.type] as? FileAttributeType,
              type == .typeDirectory else { return false }   // missing, a file, or a symlink: never followed
        let marker = dataDirectory.appendingPathComponent(Self.migrationMarker)
        guard !fm.fileExists(atPath: marker.path) else { return false }

        let parent = dataDirectory.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(dataDirectory.lastPathComponent + ".migrating", isDirectory: true)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        if (try? fm.attributesOfItem(atPath: staging.path)) != nil { try fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            for name in try fm.contentsOfDirectory(atPath: legacy.path) {
                try fm.copyItem(at: legacy.appendingPathComponent(name), to: staging.appendingPathComponent(name))
            }
            if (try? fm.attributesOfItem(atPath: dataDirectory.path)) == nil {
                try Data().write(to: staging.appendingPathComponent(Self.migrationMarker))
                try fm.moveItem(at: staging, to: dataDirectory)   // rename(2): atomic on the same volume
                return true
            }
            let moved = try Self.mergeMissing(from: staging, into: dataDirectory, fileManager: fm)
            try Data().write(to: marker)
            try? fm.removeItem(at: staging)
            return moved
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    static let migrationMarker = ".migrated-from-legacy"

    /// Moves every entry of `src` that `dst` lacks (directories present on both sides are merged). Never overwrites.
    private static func mergeMissing(from src: URL, into dst: URL, fileManager fm: FileManager) throws -> Bool {
        var moved = false
        for name in try fm.contentsOfDirectory(atPath: src.path) {
            let s = src.appendingPathComponent(name), d = dst.appendingPathComponent(name)
            let st = (try? fm.attributesOfItem(atPath: s.path))?[.type] as? FileAttributeType
            let dt = (try? fm.attributesOfItem(atPath: d.path))?[.type] as? FileAttributeType
            if dt == nil {
                try fm.moveItem(at: s, to: d); moved = true
            } else if st == .typeDirectory, dt == .typeDirectory {
                if try mergeMissing(from: s, into: d, fileManager: fm) { moved = true }
            }
        }
        return moved
    }

}
