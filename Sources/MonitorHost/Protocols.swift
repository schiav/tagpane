import MonitorCore
import MonitorMedia
import MonitorNet

/// What the host needs from the signaling server: just shutting it down.
public protocol SignalServer: Sendable {
    func stop() async throws
}

/// What the host needs from the media engine: start (returns the offer SDP), apply the answer, stop.
public protocol MediaEngineProtocol: Sendable {
    func start(displayID: UInt32) async throws -> String
    func applyAnswer(_ sdp: String) async throws -> NegotiatedH264
    func stop() async
    /// P29b: replaces the candidate IPv4 allow-list (the bind address changed).
    func updateAllowedCandidateAddresses(_ addresses: [String]) async
}

extension MediaEngineProtocol {
    public func updateAllowedCandidateAddresses(_ addresses: [String]) async {}
}

extension MonitorServer: SignalServer {}
extension MediaEngine: MediaEngineProtocol {}
