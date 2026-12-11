/// Sender bandwidth-estimate policy. WebRTC starts its estimate low and ramps up, so the G-S2 first
/// bitrate sample was ~708 kbps and the session began blurry. We seed the estimate instead.
public enum BitratePolicy {
    /// Floor for the bandwidth estimate (bits per second).
    public static let minBps = 300_000
    /// Initial bandwidth estimate (bits per second); forced via `setBweMinBitrateBps:currentBitrateBps:maxBitrateBps:`.
    public static let startBps = 1_500_000
    /// Ceiling for the estimate and for the encoder (bits per second).
    public static let maxBps = 3_000_000

    public static var isConsistent: Bool { 0 < minBps && minBps < startBps && startBps < maxBps }

    /// Numbers only, for the `bwe-config` log event.
    public static var logFields: [String: String] {
        ["minBps": String(minBps), "startBps": String(startBps), "maxBps": String(maxBps)]
    }
}
