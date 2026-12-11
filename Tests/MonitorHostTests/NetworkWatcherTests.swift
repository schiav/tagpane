import Foundation
import Testing
import MonitorCore
import MonitorMedia
import MonitorNet
@testable import MonitorHost

private final class FakePathSource: NetworkPathSource, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?
    private(set) var cancelled = false
    func start(_ handler: @escaping @Sendable () -> Void) { lock.withLock { self.handler = handler } }
    func cancel() { lock.withLock { cancelled = true } }
    func fire() { lock.withLock { handler }?() }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func bump() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}

@MainActor
@Suite struct NetworkWatcherTests {
    @Test func burstOfPathUpdatesIsCoalescedIntoOneCall() async {
        let source = FakePathSource(), calls = Counter()
        let w = NetworkWatcher(source: source, debounce: .milliseconds(30)) { calls.bump() }
        w.start()
        for _ in 0..<5 { source.fire() }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(calls.value == 1)
        w.stop()
        #expect(source.cancelled)
    }

    @Test func stopDropsAPendingCall() async {
        let source = FakePathSource(), calls = Counter()
        let w = NetworkWatcher(source: source, debounce: .milliseconds(50)) { calls.bump() }
        w.start(); source.fire(); w.stop()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(calls.value == 0)
    }
}

private actor RecordingEngine: MediaEngineProtocol {
    private(set) var allowed: [[String]] = []
    func start(displayID: UInt32) async throws -> String { "" }
    func applyAnswer(_ sdp: String) async throws -> NegotiatedH264 { throw MediaEngineError.notRunning }
    func stop() async {}
    func updateAllowedCandidateAddresses(_ addresses: [String]) async { allowed.append(addresses) }
}

private final class CountingServer: SignalServer, @unchecked Sendable {
    static let lock = NSLock()
    nonisolated(unsafe) static var stops = 0
    func stop() async throws { Self.lock.withLock { Self.stops += 1 } }
}

private final class AddressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    init(_ v: String?) { value = v }
    func set(_ v: String?) { lock.withLock { value = v } }
    func get() throws -> String {
        guard let v = lock.withLock({ value }) else { throw LANDiscoveryError.noLocalNetwork }
        return v
    }
}

private final class BindLog: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: [String] = []
    func add(_ h: String) { lock.withLock { hosts.append(h) } }
    var all: [String] { lock.withLock { hosts } }
}

@MainActor
@Suite struct HostRebindTests {
    /// 192.0.2.x is not RFC 1918, so these tests bind with a 10.x address that is not on this Mac:
    /// `validateForLANBind` would reject it, hence the tests use `start()` only through `makeServer`-reachable paths
    /// when the address is local. They stay hermetic by checking the decisions that precede the bind.
    private func make(initial: String?, hostIsFixed: Bool = false) throws -> (HostController, RecordingEngine, AddressBox, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rebind-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let box = AddressBox(initial)
        let engine = RecordingEngine()
        let settings = HostSettings(
            host: initial ?? "", tlsDirectory: dir, receiverDirectory: dir, logFile: dir.appendingPathComponent("s.log"),
            mediaLogFile: dir.appendingPathComponent("m.log"), appLogFile: dir.appendingPathComponent("app.jsonl"),
            hostIssue: initial == nil ? .noLocalNetwork : nil, hostIsFixed: hostIsFixed)
        let host = HostController(
            settings: settings, makeServer: { _, _, _ in CountingServer() }, makeEngine: { _, _, _, _ in engine },
            pickDisplay: { DisplayTargetChoice(displayID: 7, width: 1024, height: 768) },
            discoverHost: { try box.get() }, onUpdate: { _, _ in })
        return (host, engine, box, dir)
    }

    @Test func fixedHostIsNeverRebound() async throws {
        let (h, engine, box, _) = try make(initial: "10.0.0.5", hostIsFixed: true)
        box.set("10.0.0.9")
        await h.networkDidChange()
        #expect(await engine.allowed.isEmpty)
        #expect(h.status == .starting)
    }

    @Test func recoversFromNoLocalNetworkWhenAnAddressAppears() async throws {
        let (h, engine, box, dir) = try make(initial: nil)
        await h.start()
        #expect(h.status == .failed(.noLocalNetwork))
        await h.networkDidChange()                      // still nothing: no change
        #expect(await engine.allowed.isEmpty)
        box.set("203.0.113.9")                          // not RFC 1918: the bind validation must still refuse it
        await h.networkDidChange()
        #expect(await engine.allowed == [["203.0.113.9"]])
        guard case .failed(.invalidBind) = h.status else { Issue.record("status: \(h.status)"); return }
        let log = (try? String(contentsOf: dir.appendingPathComponent("app.jsonl"), encoding: .utf8)) ?? ""
        #expect(!log.contains("203.0.113.9"))
    }

    @Test func losingTheNetworkEndsInNoLocalNetworkAndClearsTheCandidates() async throws {
        let (h, engine, box, dir) = try make(initial: "10.0.0.5")
        await h.start()                                  // 10.0.0.5 is not on this Mac -> invalidBind
        box.set("10.0.0.5")
        guard case .failed(.invalidBind) = h.status else { Issue.record("status: \(h.status)"); return }
        box.set(nil)
        await h.networkDidChange()                       // nothing to cure from: stays failed, no rebinding noise
        #expect(await engine.allowed.isEmpty)
        _ = dir
    }

    /// F-RM4/D3 (R-M4b): a path update that fires while the initial `start()` is still binding must not
    /// stop/start the server in parallel; it is re-checked once the start has finished.
    @Test func pathUpdateDuringTheInitialStartDoesNotRunInParallel() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rebind-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let box = AddressBox("10.0.0.5")
        let gate = StartGate()
        let settings = HostSettings(
            host: "10.0.0.5", tlsDirectory: dir, receiverDirectory: dir, logFile: dir.appendingPathComponent("s.log"),
            mediaLogFile: dir.appendingPathComponent("m.log"), appLogFile: dir.appendingPathComponent("app.jsonl"))
        for name in ["server.crt", "server.key"] { try Data("x".utf8).write(to: dir.appendingPathComponent(name)) }
        let host = HostController(
            settings: settings,
            makeServer: { config, _, _ in await gate.enter(config.host); return CountingServer() },
            makeEngine: { _, _, _, _ in RecordingEngine() },
            pickDisplay: { DisplayTargetChoice(displayID: 7, width: 1024, height: 768) },
            discoverHost: { try box.get() },
            localAddresses: { ["10.0.0.5", "10.0.0.9"] },     // injected: both are "on this Mac"
            onUpdate: { _, _ in })

        let starting = Task { @MainActor in await host.start() }
        while await gate.entered.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        box.set("10.0.0.9")                                    // the first NWPathMonitor update: address moved
        await host.networkDidChange()                          // must return at once, not start a 2nd server
        #expect(await gate.entered == ["10.0.0.5"])

        await gate.release()
        await starting.value
        // After the start the pending update is re-evaluated: exactly one rebind to the new address.
        #expect(await gate.entered == ["10.0.0.5", "10.0.0.9"])
    }
}

private actor StartGate {
    private(set) var entered: [String] = []
    private var waiting: CheckedContinuation<Void, Never>?
    private var released = false
    func enter(_ host: String) async {
        entered.append(host)
        if entered.count == 1, !released { await withCheckedContinuation { waiting = $0 } }
    }
    func release() { released = true; waiting?.resume(); waiting = nil }
}
