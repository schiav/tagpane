import Foundation
import NIOHTTP1

/// Public identity of the server: the LAN IPv4 plus optional mDNS names, and the bound port.
/// `Host` and `Origin` are validated against the whole list of authorities (`<name>.local:port`,
/// `<IP>:port`); the comparison is exact (no trailing dot, no other port or scheme) but case-insensitive.
public struct ServerIdentity: Sendable, Equatable {
    public let publicHost: String
    public let port: Int
    /// Additional host names (already sanitized, e.g. `example-mac.local`), lowercased, without duplicates.
    public let hostNames: [String]

    public init(publicHost: String, port: Int, hostNames: [String] = []) {
        self.publicHost = publicHost
        self.port = port
        var seen: Set<String> = [publicHost.asciiLowercased]
        var names: [String] = []
        for raw in hostNames {
            guard let n = Self.sanitizedMDNSName(raw)?.asciiLowercased, seen.insert(n).inserted else { continue }
            names.append(n)
        }
        self.hostNames = names
    }

    /// Primary authority (the LAN IP), kept for callers that need a single value.
    public var hostHeader: String { "\(publicHost):\(port)" }
    /// Primary origin.
    public var origin: String { "https://\(hostHeader)" }

    /// Every accepted `Host` value, lowercased: the IP first, then the names.
    public var hostHeaders: [String] { ([publicHost.asciiLowercased] + hostNames).map { "\($0):\(port)" } }
    /// Every accepted `Origin` value, lowercased.
    public var origins: [String] { hostHeaders.map { "https://\($0)" } }

    public func isAllowedHost(_ value: String?) -> Bool {
        guard let value else { return false }
        return hostHeaders.contains(value.asciiLowercased)
    }

    public func isAllowedOrigin(_ value: String?) -> Bool {
        // The scheme must be exactly lowercase `https://`; only the authority is case-insensitive.
        guard let value, value.hasPrefix("https://") else { return false }
        return hostHeaders.contains(String(value.dropFirst(8)).asciiLowercased)
    }

    /// Same as the POC CSP, with `connect-src 'self' wss://<authority>` for each authority.
    public var contentSecurityPolicy: String {
        let wss = hostHeaders.map { "wss://\($0)" }.joined(separator: " ")
        return [
            "default-src 'none'",
            "script-src 'self'",
            "style-src 'self'",
            "connect-src 'self' \(wss)",
            "media-src 'self' blob:",
            "img-src 'self'",
            "base-uri 'none'",
            "form-action 'none'",
            "frame-ancestors 'none'",
        ].joined(separator: "; ")
    }

    // MARK: mDNS name

    /// Turns a system host name into `<label>.local`, or `nil` when it is not a single safe DNS label:
    /// only `[A-Za-z0-9-]` (1...63, no leading/trailing hyphen), optionally followed by `.local`.
    public static func sanitizedMDNSName(_ raw: String) -> String? {
        var label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if label.lowercased().hasSuffix(".local") { label = String(label.dropLast(6)) }
        guard (1...63).contains(label.utf8.count), !label.hasPrefix("-"), !label.hasSuffix("-") else { return nil }
        let ok = label.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D }
        return ok ? "\(label).local" : nil
    }

    /// mDNS name of this Mac, discovered at run time (`scutil --get LocalHostName`, falling back to
    /// `ProcessInfo.hostName`), or `nil` when neither is a safe name.
    public static func systemMDNSName() -> String? {
        if let n = scutilLocalHostName(), let s = sanitizedMDNSName(n) { return s }
        return sanitizedMDNSName(ProcessInfo.processInfo.hostName)
    }

    private static func scutilLocalHostName() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
        p.arguments = ["--get", "LocalHostName"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

enum SecurityHeaders {
    /// `baseHeaders()` da POC: presentes em toda resposta (200, 403, 404, 405...).
    static func headers(identity: ServerIdentity, extra: [(String, String)] = []) -> HTTPHeaders {
        var h = HTTPHeaders()
        h.add(name: "Cache-Control", value: "no-store")
        h.add(name: "X-Content-Type-Options", value: "nosniff")
        h.add(name: "Referrer-Policy", value: "no-referrer")
        h.add(name: "Content-Security-Policy", value: identity.contentSecurityPolicy)
        for (k, v) in extra { h.add(name: k, value: v) }
        return h
    }
}

extension String {
    /// Lowercases only A-Z. `lowercased()` is Unicode-aware (U+212A KELVIN SIGN -> "k"), which would let a
    /// non-ASCII Host match an ASCII name.
    var asciiLowercased: String {
        String(decoding: utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 32 : $0 }, as: UTF8.self)
    }
}
