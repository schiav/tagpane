import CryptoKit
import Foundation

// Remembered-device registry (plan §3.3). Pure value: clock and randomness are injected.
// Only SHA-256(token) is kept, so a leaked `devices.json` does not authenticate anyone.
// Persistence (0600, atomic write) lives in MonitorHost (`DeviceStore`).

/// Secret returned once at issue time. Only `reveal()` hands out the text; printing, interpolation,
/// `dump` and `String(reflecting:)` show a mask so a careless log cannot leak it.
public struct DeviceToken: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let value: String
    init(_ value: String) { self.value = value }
    public func reveal() -> String { value }
    public var description: String { "Token(•••)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
    public static func == (l: DeviceToken, r: DeviceToken) -> Bool { constantTimeEqual(l.value, r.value) }
}

public struct DeviceCredential: Sendable, Equatable {
    public let deviceId: String
    public let token: DeviceToken
}

public struct DeviceRecord: Sendable, Equatable, Codable {
    public let deviceId: String
    public var label: String
    /// Lowercase hex of SHA-256(token).
    public let tokenHash: String
    /// Wall-clock epoch milliseconds.
    public let createdAt: Int
    public var lastSeenAt: Int
    public var lastIP: String
    /// Touch control choice. Optional so that `devices.json` written without the field still decodes (a required
    /// field would get the file moved aside and the pairing lost); absent means off.
    public var touchControl: Bool?

    public var allowsTouch: Bool { touchControl ?? false }
}

public enum DeviceRegistryError: Error, Sendable, Equatable {
    case limitReached
}

public enum DeviceVerifyError: Error, Sendable, Equatable {
    /// No such `deviceId` (maps to `DEVICE_UNKNOWN`).
    case unknownDevice
    /// Known device, wrong token (maps to `AUTH_FAILED`).
    case invalidToken
}

public struct DeviceRegistry: Sendable, Codable {
    public typealias Clock = @Sendable () -> Int
    public typealias RandomBytes = @Sendable (Int) -> [UInt8]

    public static let currentVersion = 1
    public static let defaultMaxDevices = 8
    public static let maxLabelLength = 64
    /// Stored for a device with no usable name. Presentation resolves it with `Strings.deviceName(_:)`, so the
    /// stored value never carries a language.
    public static let fallbackLabel = ""
    /// Older registries stored this Portuguese word; it is read back as `fallbackLabel`.
    static let legacyFallbackLabel = "Dispositivo"

    public static let wallClockMs: Clock = { Int(Date().timeIntervalSince1970 * 1000) }
    public static let systemRandomBytes: RandomBytes = { n in
        var g = SystemRandomNumberGenerator()
        return (0..<n).map { _ in UInt8.random(in: .min ... .max, using: &g) }
    }

    private var records: [DeviceRecord]
    private let maxDevices: Int
    private let now: Clock
    private let randomBytes: RandomBytes

    public init(
        maxDevices: Int = DeviceRegistry.defaultMaxDevices,
        now: @escaping Clock = DeviceRegistry.wallClockMs,
        randomBytes: @escaping RandomBytes = DeviceRegistry.systemRandomBytes
    ) {
        self.records = []
        self.maxDevices = maxDevices
        self.now = now
        self.randomBytes = randomBytes
    }

    // MARK: Codable (format v1: {"version":1,"devices":[...]})

    private enum CodingKeys: String, CodingKey { case version, devices }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: c, debugDescription: "unsupported version \(version)")
        }
        let devices = try c.decode([DeviceRecord].self, forKey: .devices)
        guard devices.count <= Self.defaultMaxDevices else {
            throw DecodingError.dataCorruptedError(forKey: .devices, in: c, debugDescription: "too many devices")
        }
        // F-RM4/S3: a duplicated `deviceId` keeps the most recently seen record.
        var kept: [DeviceRecord] = []
        for d in devices {
            if let i = kept.firstIndex(where: { $0.deviceId == d.deviceId }) {
                if d.lastSeenAt >= kept[i].lastSeenAt { kept[i] = d }
            } else { kept.append(d) }
        }
        self.records = kept
        self.maxDevices = Self.defaultMaxDevices
        self.now = Self.wallClockMs
        self.randomBytes = Self.systemRandomBytes
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.currentVersion, forKey: .version)
        try c.encode(records, forKey: .devices)
    }

    // MARK: API

    /// Registered devices, oldest first.
    public var list: [DeviceRecord] { records }

    /// No room for another device (`issue` would fail with `limitReached`).
    public var isFull: Bool { records.count >= maxDevices }

    /// Issues a new credential: 128-bit hex `deviceId`, 256-bit base64url token. The token is
    /// returned once; only its hash is stored.
    public mutating func issue(label: String, ip: String) -> Result<DeviceCredential, DeviceRegistryError> {
        guard records.count < maxDevices else { return .failure(.limitReached) }
        let id = randomBytes(16).map { String(format: "%02x", $0) }.joined()
        let token = Self.base64URL(randomBytes(32))
        let t = now()
        records.append(DeviceRecord(
            deviceId: id, label: Self.sanitize(label), tokenHash: Self.hash(token),
            createdAt: t, lastSeenAt: t, lastIP: ip))
        return .success(DeviceCredential(deviceId: id, token: DeviceToken(token)))
    }

    /// Constant-time check of the token hash. Always hashes and compares, even for an unknown id,
    /// so the work done does not reveal whether the id exists.
    public func verify(deviceId: String, token: String) -> Result<DeviceRecord, DeviceVerifyError> {
        let candidate = Self.hash(token)
        let record = records.first { constantTimeEqual($0.deviceId, deviceId) }
        let equal = constantTimeEqual(candidate, record?.tokenHash ?? String(repeating: "0", count: 64))
        guard let record else { return .failure(.unknownDevice) }
        return equal ? .success(record) : .failure(.invalidToken)
    }

    /// Removes the device. `true` if it existed.
    @discardableResult
    public mutating func revoke(deviceId: String) -> Bool {
        guard let i = records.firstIndex(where: { $0.deviceId == deviceId }) else { return false }
        records.remove(at: i)
        return true
    }

    /// Updates `lastSeenAt` and the last IP. `true` if the device exists.
    @discardableResult
    public mutating func markSeen(deviceId: String, ip: String) -> Bool {
        guard let i = records.firstIndex(where: { $0.deviceId == deviceId }) else { return false }
        records[i].lastSeenAt = now()
        records[i].lastIP = ip
        return true
    }

    /// Local user choice for one device. `false` when the id is unknown.
    @discardableResult
    public mutating func setTouchControl(deviceId: String, allowed: Bool) -> Bool {
        guard let i = records.firstIndex(where: { $0.deviceId == deviceId }) else { return false }
        records[i].touchControl = allowed ? true : nil
        return true
    }

    public func allowsTouch(deviceId: String) -> Bool {
        records.first { $0.deviceId == deviceId }?.allowsTouch ?? false
    }

    // MARK: Helpers

    static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func base64URL(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func sanitize(_ label: String) -> String {
        let cleaned = String(String.UnicodeScalarView(label.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
        }))
        let trimmed = cleaned.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? fallbackLabel : String(trimmed.prefix(maxLabelLength))
    }
}
