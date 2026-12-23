import Foundation
import MonitorCore

/// Remembers which screen is the iPad monitor (`monitor.json`, mode 0600), so it can still be told apart from
/// other externals when its resolution is wrong. The file holds hardware identifiers: warnings never quote it.
@MainActor
public final class MonitorIdentityStore {
    public typealias Warn = (String) -> Void

    public private(set) var identity: DisplayIdentity?
    private let file: URL
    private let warn: Warn

    public init(
        file: URL,
        warn: @escaping Warn = { FileHandle.standardError.write(Data("warning: \($0)\n".utf8)) }
    ) {
        self.file = file
        self.warn = warn
        identity = Self.load(file, warn: warn)
    }

    /// `MonitorStatus.evaluate` with the remembered identity; a ready monitor becomes the remembered one.
    public func status(displays: [DisplayCandidate], primaryID: UInt32) -> MonitorStatus {
        let status = MonitorStatus.evaluate(displays: displays, primaryID: primaryID, remembered: identity)
        guard status == .ready,
              let choice = try? DisplayTarget.pickExtended(displays: displays, primaryID: primaryID),
              let seen = displays.first(where: { $0.id == choice.displayID })?.identity
        else { return status }
        remember(seen)
        return status
    }

    private func remember(_ seen: DisplayIdentity) {
        guard seen != identity else { return }
        identity = seen
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(seen).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            warn("could not save \(file.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private static func load(_ file: URL, warn: Warn) -> DisplayIdentity? {
        do {
            return try JSONDecoder().decode(DisplayIdentity.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            warn("ignoring unreadable \(file.lastPathComponent); expected {vendor, model, serial}")
            return nil
        }
    }
}
