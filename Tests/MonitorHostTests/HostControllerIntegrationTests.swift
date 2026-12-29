import Foundation
import Testing
import MonitorCore
import MonitorMedia
import MonitorNet
@testable import MonitorHost

// Integration tests for HostController with doubles for the signaling server and the media engine.
// The real SessionController runs underneath; only the network, WebRTC and display enumeration are faked.

private let offerSDP = [
    "v=0", "o=- 4611731400430051336 2 IN IP4 198.51.100.7", "s=-", "t=0 0", "a=group:BUNDLE 0",
    "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 0.0.0.0", "a=ice-ufrag:ufragSYN1",
    "a=ice-pwd:pwdSYNTHETIC0123456789ab", "a=fingerprint:sha-256 AA:BB:CC:DD:SYNTHETIC-FP", "a=mid:0",
    "a=sendonly", "a=rtcp-mux", "a=rtpmap:102 H264/90000",
    "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
    "a=candidate:1 1 udp 2122260223 192.0.2.10 54321 typ host generation 0",
].joined(separator: "\r\n") + "\r\n"

private let answerSDP = [
    "v=0", "o=- 1 2 IN IP4 198.51.100.7", "s=-", "t=0 0", "a=group:BUNDLE 0",
    "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 0.0.0.0", "a=ice-ufrag:ufragSYN2",
    "a=ice-pwd:pwdSYNTHETIC0123456789cd", "a=fingerprint:sha-256 AA:BB:CC:DD:SYNTHETIC-FP", "a=mid:0",
    "a=recvonly", "a=rtcp-mux", "a=rtpmap:102 H264/90000",
    "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
].joined(separator: "\r\n") + "\r\n"

private final class FakeConnection: SessionConnection, @unchecked Sendable {
    let id = "ws-1"
    let ip = "192.168.1.20"
    private let lock = NSLock()
    private var _sent: [[String: Any]] = []
    func send(text: String) {
        guard let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        lock.withLock { _sent.append(o) }
    }
    func close(_ kind: SessionClose) {}
    func markHello() {}
    func markAuthenticated() {}
    var sent: [[String: Any]] { lock.withLock { _sent } }
    func messages(ofType type: String) -> [[String: Any]] { sent.filter { $0["type"] as? String == type } }
}

/// Engine double. `start` can be held open to reproduce a `stop()` that arrives while it is in flight.
private actor FakeEngine: MediaEngineProtocol {
    private(set) var running = false
    private(set) var startCalls = 0
    private(set) var stopCalls = 0
    private(set) var appliedAnswers = 0
    private var gate: CheckedContinuation<Void, Never>?
    private var holdStart: Bool

    init(holdStart: Bool = false) { self.holdStart = holdStart }

    func start(displayID: UInt32) async throws -> String {
        startCalls += 1
        if holdStart { await withCheckedContinuation { gate = $0 } }
        running = true   // like the real engine: capture and peer come up even if the caller was cancelled meanwhile
        return offerSDP
    }

    func applyAnswer(_ sdp: String) async throws -> NegotiatedH264 {
        appliedAnswers += 1
        return try SdpInfo.validateAnswer(sdp).get()
    }

    func stop() async { stopCalls += 1; running = false }

    func releaseStart() { holdStart = false; gate?.resume(); gate = nil }
    var startIsWaiting: Bool { gate != nil }
}

@MainActor private final class FakeActivity: DisplayActivity {
    private(set) var begins = 0, ends = 0
    var active = false
    func begin() { begins += 1; active = true }
    func end() { ends += 1; active = false }
}

private struct FakeServer: SignalServer { func stop() async throws {} }

private final class FakeClock: @unchecked Sendable {
    var now: TimeInterval = 2_000_000
    func advance(_ s: TimeInterval) { now += s }
}
private final class NoticeCounter: @unchecked Sendable { var count = 0; var lastPhase: SessionPhase? }

private final class FakeInputTrust: @unchecked Sendable { var trusted = true; var requests = 0 }

/// Captures the `onFailure` callback the host hands to the engine factory.
private final class FailureHook: @unchecked Sendable {
    private let lock = NSLock()
    private var fn: (@Sendable (SignalReason) -> Void)?
    func set(_ f: @escaping @Sendable (SignalReason) -> Void) { lock.withLock { fn = f } }
    func fire(_ r: SignalReason) { lock.withLock { fn }?(r) }
}

/// Captures the `onStats` callback the host hands to the engine factory.
private final class StatsHook: @unchecked Sendable {
    private let lock = NSLock()
    private var fn: (@Sendable (MediaStatsReport) -> Void)?
    func set(_ f: @escaping @Sendable (MediaStatsReport) -> Void) { lock.withLock { fn = f } }
    func fire(_ r: MediaStatsReport) { lock.withLock { fn }?(r) }
}

@MainActor
private struct Harness {
    let host: HostController
    let engine: FakeEngine
    let conn = FakeConnection()
    let failure = FailureHook()
    let stats = StatsHook()
    let dir: URL

    let activity = FakeActivity()
    let clock = FakeClock()
    let notices = NoticeCounter()
    let accessibility = FakeInputTrust()

    init(
        holdStart: Bool = false, dir existing: URL? = nil, windowsOnTarget: Bool? = true,
        probe: (@Sendable () -> Bool?)? = nil
    ) {
        let clock = self.clock, notices = self.notices, accessibility = self.accessibility
        let engine = FakeEngine(holdStart: holdStart)
        let failure = self.failure, stats = self.stats
        dir = existing ?? FileManager.default.temporaryDirectory.appendingPathComponent("host-test-\(UUID().uuidString)")
        let settings = HostSettings(
            host: "10.0.0.33", port: 8443, tlsDirectory: dir, receiverDirectory: dir,
            logFile: dir.appendingPathComponent("session.log"), mediaLogFile: dir.appendingPathComponent("media.log"),
            appLogFile: dir.appendingPathComponent("app.jsonl"),
            devicesFile: existing == nil ? nil : dir.appendingPathComponent("devices.json"))
        host = HostController(
            settings: settings,
            makeServer: { _, _, _ in FakeServer() },
            makeEngine: { _, _, onStats, onFailure in stats.set(onStats); failure.set(onFailure); return engine },
            pickDisplay: { DisplayTargetChoice(displayID: 7, width: 1024, height: 768) },
            displayActivity: activity,
            clock: { clock.now }, windowsOnTarget: { probe?() ?? windowsOnTarget },
            onDisconnectNotice: { notices.count += 1 },
            isInputTrusted: { accessibility.trusted }, requestInputAccess: { accessibility.requests += 1 },
            onUpdate: { _, state in notices.lastPhase = state.phase })
        self.engine = engine
    }

    var phase: SessionPhase { host.session.publicState().phase }

    /// Source ready, iPad connects with the right PIN, user approves.
    func pairAndApprove(remember: Bool = false) throws -> String {
        try host.session.sourceReady(HostController.source).get()
        let pin = try #require(host.session.publicState().pin).reveal()
        host.session.onOpen(conn)
        let caps = #"{"userAgent":"TEST-UA","secureContext":true,"rtcPeerConnection":true,"mediaStream":true,"videoSrcObject":true,"promises":true,"getStats":true}"#
        host.session.onText(#"{"v":1,"type":"pair-request","pin":"\#(pin)","capabilities":\#(caps)\#(remember ? #","remember":true"# : "")}"#, from: conn)
        try host.session.approve().get()
        return try #require(conn.messages(ofType: "paired").first?["sessionId"] as? String)
    }

    /// Drives the session to STREAMING (offer sent, answer applied, `playing`).
    func stream(_ sid: String) async throws {
        receiverReady(sid)
        #expect(await eventually { !conn.messages(ofType: "offer").isEmpty })
        host.session.onText(
            #"{"v":1,"type":"answer","sessionId":"\#(sid)","sdp":\#(jsonString(answerSDP))}"#, from: conn)
        #expect(await eventually { await engine.appliedAnswers == 1 })
        host.session.onText(#"{"v":1,"type":"playing","sessionId":"\#(sid)","width":1024,"height":768}"#, from: conn)
        #expect(phase == .streaming)
    }

    func receiverReady(_ sid: String) {
        host.session.onText(#"{"v":1,"type":"receiver-ready","sessionId":"\#(sid)"}"#, from: conn)
    }
}

/// Polls the main actor until `condition` holds (the host hops through `Task { @MainActor }`).
@MainActor
private func eventually(_ what: String = "", _ condition: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@MainActor
@Suite struct HostControllerIntegrationTests {
    private static let caps = #"{"userAgent":"TEST-UA","secureContext":true,"rtcPeerConnection":true,"mediaStream":true,"videoSrcObject":true,"promises":true,"getStats":true}"#

    private func newDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("host-persist-\(UUID().uuidString)", isDirectory: true)
    }

    /// Opens a socket on a fresh host and sends `resume`; returns the connection to inspect the reply.
    private func resume(on h: Harness, deviceId: String, token: String) throws -> FakeConnection {
        try h.host.session.sourceReady(HostController.source).get()
        let c = FakeConnection()
        h.host.session.onOpen(c)
        h.host.session.onText(
            #"{"v":1,"type":"resume","deviceId":"\#(deviceId)","token":"\#(token)","capabilities":\#(Self.caps)}"#, from: c)
        return c
    }

    private func inputStates(_ c: FakeConnection) -> [Bool] {
        c.messages(ofType: "input-state").compactMap { $0["enabled"] as? Bool }
    }

    @Test func turningTouchOnWithoutAccessibilityAsksAndStaysOff() throws {
        let h = Harness()
        h.accessibility.trusted = false
        _ = try h.pairAndApprove(remember: true)
        let id = try #require(h.host.session.deviceList().first).deviceId
        #expect(h.accessibility.requests == 0)
        #expect(h.host.setTouchControl(deviceId: id, allowed: true) == .needsAccessibility)
        #expect(h.accessibility.requests == 1)
        #expect(h.host.session.deviceList().first?.allowsTouch == false)
    }

    @Test func theTouchChoiceSurvivesARestartAndAsksNothingByItself() async throws {
        let dir = newDir()
        let first = Harness(dir: dir)
        _ = try first.pairAndApprove(remember: true)
        let id = try #require(first.host.session.deviceList().first).deviceId
        let token = try #require(first.conn.messages(ofType: "credential").first?["token"] as? String)
        #expect(first.host.setTouchControl(deviceId: id, allowed: true) == .applied)

        let second = Harness(dir: dir)
        #expect(second.host.session.deviceList().first?.allowsTouch == true)
        second.accessibility.trusted = false
        let c = try resume(on: second, deviceId: id, token: token)
        let sid = try #require(c.messages(ofType: "paired").first?["sessionId"] as? String)
        second.host.session.onText(#"{"v":1,"type":"receiver-ready","sessionId":"\#(sid)"}"#, from: c)
        #expect(await eventually { !c.messages(ofType: "offer").isEmpty })
        second.host.session.onText(#"{"v":1,"type":"answer","sessionId":"\#(sid)","sdp":\#(jsonString(answerSDP))}"#, from: c)
        second.host.session.onText(#"{"v":1,"type":"playing","sessionId":"\#(sid)","width":1024,"height":768}"#, from: c)
        #expect(second.phase == .streaming)
        #expect(inputStates(c).isEmpty && second.accessibility.requests == 0)
    }

    /// P53b: the real host feeds `DisconnectNotice`: a drop of 30 s without reconnecting posts one notice.
    @Test func socketDropForThirtySecondsRaisesOneNotice() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        try await h.stream(sid)
        #expect(await eventually { h.notices.lastPhase == .streaming })   // the host saw it streaming
        h.host.session.onClose(h.conn)
        #expect(await eventually { h.notices.lastPhase != .streaming })
        h.clock.advance(29); h.host.tick()
        #expect(h.notices.count == 0)
        h.clock.advance(1); h.host.tick()
        #expect(await eventually { h.notices.count == 1 })
        h.clock.advance(60); h.host.tick()
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.notices.count == 1)
    }

    @Test func userStopNeverRaisesANotice() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        try await h.stream(sid)
        #expect(await eventually { h.notices.lastPhase == .streaming })
        h.host.userEndedSession()
        h.host.session.stopSession()
        #expect(await eventually { h.notices.lastPhase != .streaming })
        h.clock.advance(120); h.host.tick()
        #expect(h.notices.count == 0)
    }

    @Test func noWindowsOnTheIPadDisplayMeansNoNotice() async throws {
        let h = Harness(windowsOnTarget: false)
        let sid = try h.pairAndApprove()
        try await h.stream(sid)
        #expect(await eventually { h.notices.lastPhase == .streaming })   // the host saw it streaming
        h.host.session.onClose(h.conn)
        #expect(await eventually { h.notices.lastPhase != .streaming })
        h.clock.advance(31); h.host.tick()
        try await Task.sleep(for: .milliseconds(80))
        #expect(h.notices.count == 0)
    }

    /// R-M6 I3: the Accessibility probe is slow; `tick()` must return at once and the notice arrives afterwards.
    @Test func slowWindowsProbeNeverBlocksTheTick() async throws {
        let h = Harness(probe: { Thread.sleep(forTimeInterval: 0.5); return true })
        let sid = try h.pairAndApprove()
        try await h.stream(sid)
        #expect(await eventually { h.notices.lastPhase == .streaming })
        h.host.session.onClose(h.conn)
        #expect(await eventually { h.notices.lastPhase != .streaming })
        h.clock.advance(31)
        let began = Date()
        h.host.tick()
        #expect(Date().timeIntervalSince(began) < 0.2, "tick waited for the probe")
        #expect(h.notices.count == 0)
        #expect(await eventually { h.notices.count == 1 })
    }

    /// R-M6 I1: a night of sleep is not an iPad drop; neither is a drop that was pending when the Mac slept.
    @Test func sleepAndWakeNeverRaiseANotice() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        try await h.stream(sid)
        #expect(await eventually { h.notices.lastPhase == .streaming })
        h.host.systemWillSleep()
        #expect(await eventually { h.notices.lastPhase != .streaming })
        h.clock.advance(8 * 3600)                  // monotonic clocks do not count sleep; even if one did, no notice
        await h.host.systemDidWake()
        h.host.tick()
        try await Task.sleep(for: .milliseconds(80))
        #expect(h.notices.count == 0)
    }

    /// R-M6 M3 (decision): a `stop` coming FROM the iPad still raises the notice, because the windows stay on its
    /// display just the same. Only the user's own stop on the Mac (Parar) is silent.
    @Test func stopFromTheIPadStillRaisesTheNotice() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        try await h.stream(sid)
        #expect(await eventually { h.notices.lastPhase == .streaming })
        h.host.session.onText(#"{"v":1,"type":"stop","sessionId":"\#(sid)","reason":"USER_STOP"}"#, from: h.conn)
        #expect(await eventually { h.notices.lastPhase != .streaming })
        h.clock.advance(31); h.host.tick()
        #expect(await eventually { h.notices.count == 1 })
    }

    /// F-RM4/M1: pair with remember -> recreate the host -> resume accepted.
    @Test func rememberedDeviceSurvivesRecreatingTheHost() async throws {
        let dir = newDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let first = Harness(dir: dir)
        _ = try first.pairAndApprove(remember: true)
        let cred = try #require(first.conn.messages(ofType: "credential").first)
        let deviceId = try #require(cred["deviceId"] as? String), token = try #require(cred["token"] as? String)
        #expect(await eventually { FileManager.default.fileExists(atPath: dir.appendingPathComponent("devices.json").path) })

        let second = Harness(dir: dir)
        let c = try resume(on: second, deviceId: deviceId, token: token)
        #expect(c.messages(ofType: "paired").count == 1)
        #expect(c.messages(ofType: "error").isEmpty)
    }

    /// F-RM4/M1: revoke -> recreate the host -> resume refused.
    @Test func revokedDeviceIsRefusedAfterRecreatingTheHost() async throws {
        let dir = newDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let first = Harness(dir: dir)
        _ = try first.pairAndApprove(remember: true)
        let cred = try #require(first.conn.messages(ofType: "credential").first)
        let deviceId = try #require(cred["deviceId"] as? String), token = try #require(cred["token"] as? String)
        #expect(first.host.session.revokeDevice(deviceId: deviceId))

        let second = Harness(dir: dir)
        let c = try resume(on: second, deviceId: deviceId, token: token)
        #expect(c.messages(ofType: "paired").isEmpty)
        #expect(c.messages(ofType: "error").first?["code"] as? String == "DEVICE_UNKNOWN")
    }

    @Test func approvingAndReceiverReadySendsTheOfferToTheReceiver() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        #expect(h.phase == .negotiating)

        h.receiverReady(sid)

        #expect(await eventually { !h.conn.messages(ofType: "offer").isEmpty })
        let offer = try #require(h.conn.messages(ofType: "offer").first)
        #expect(offer["sessionId"] as? String == sid)
        #expect(offer["sdp"] as? String == offerSDP)
        #expect(await h.engine.startCalls == 1)
    }

    /// I1: `stop()` while `engine.start` is still in flight must wait for it and then tear it down;
    /// otherwise capture and peer stay up after the host reports stopped.
    @Test func stopDuringStartLeavesNoRunningEngine() async throws {
        let h = Harness(holdStart: true)
        let sid = try h.pairAndApprove()
        h.receiverReady(sid)
        #expect(await eventually { await h.engine.startIsWaiting })

        let stopping = Task { @MainActor in await h.host.stop() }
        try await Task.sleep(for: .milliseconds(100))   // let stop() cancel the task and (if buggy) run past it
        await h.engine.releaseStart()
        await stopping.value
        try await Task.sleep(for: .milliseconds(100))   // a buggy stop() lets the late start finish after this point

        #expect(await h.engine.running == false)
        #expect(await h.engine.stopCalls >= 1)
        #expect(h.conn.messages(ofType: "offer").isEmpty)
    }

    /// P30: STREAMING keeps the display awake; leaving it releases the activity.
    @Test func displayStaysAwakeOnlyWhileStreaming() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        #expect(h.activity.active == false)
        try await h.stream(sid)
        #expect(await eventually { h.activity.active })
        h.host.session.stopSession()
        #expect(await eventually { h.activity.active == false })
    }

    /// P30: sleeping ends the session with HOST_SLEEP so the iPad shows "Mac em repouso".
    @Test func sleepEndsTheSessionWithHostSleep() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        try await h.stream(sid)
        h.host.systemWillSleep()
        #expect(await eventually { !h.conn.messages(ofType: "stop").isEmpty })
        #expect(h.conn.messages(ofType: "stop").first?["reason"] as? String == SignalReason.hostSleep.rawValue)
        #expect(await eventually { h.activity.active == false })
    }

    @Test func sleepWithoutSessionDoesNothing() async throws {
        let h = Harness()
        try h.host.session.sourceReady(HostController.source).get()
        let before = h.phase
        h.host.systemWillSleep()
        #expect(h.conn.messages(ofType: "stop").isEmpty)
        #expect(h.phase == before)
    }

    @Test func periodicStatsLogCarriesTheFrameCounters() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        h.receiverReady(sid)
        #expect(await eventually { !h.conn.messages(ofType: "offer").isEmpty })
        h.host.session.onText(
            #"{"v":1,"type":"answer","sessionId":"\#(sid)","sdp":\#(jsonString(answerSDP))}"#, from: h.conn)
        #expect(await eventually { await h.engine.appliedAnswers == 1 })
        h.host.session.onText(#"{"v":1,"type":"playing","sessionId":"\#(sid)","width":1024,"height":768}"#, from: h.conn)
        #expect(h.phase == .streaming)

        h.stats.fire(MediaStatsReport(
            fps: 30, kbps: 1200, qualityLimitationReason: nil, capturedFrames: 321, droppedFrames: 7))

        let log = h.dir.appendingPathComponent("media.log")
        #expect(await eventually {
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            return text.contains("send-stats") && text.contains("321") && text.contains("droppedFrames")
        })
    }

    @Test func mediaFailureWhileStreamingStopsTheSessionWithTheRealCode() async throws {
        let h = Harness()
        let sid = try h.pairAndApprove()
        h.receiverReady(sid)
        #expect(await eventually { !h.conn.messages(ofType: "offer").isEmpty })
        h.host.session.onText(
            #"{"v":1,"type":"answer","sessionId":"\#(sid)","sdp":\#(jsonString(answerSDP))}"#, from: h.conn)
        #expect(await eventually { await h.engine.appliedAnswers == 1 })
        h.host.session.onText(#"{"v":1,"type":"playing","sessionId":"\#(sid)","width":1024,"height":768}"#, from: h.conn)
        #expect(h.phase == .streaming)

        h.failure.fire(.iceFailed)

        #expect(await eventually { !h.conn.messages(ofType: "stop").isEmpty })
        let stop = try #require(h.conn.messages(ofType: "stop").first)
        #expect(stop["reason"] as? String == SignalReason.iceFailed.rawValue)
        #expect(stop["sessionId"] as? String == sid)
        #expect(await eventually { h.phase == .idle || h.phase == .sourceReady })
        #expect(await eventually { await h.engine.stopCalls >= 1 })
    }
}

/// IP RFC 1918 real deste Mac, só para os testes que precisam de um bind válido; sem ele o teste não roda.
private func lanIP() -> String? {
    try? LANDiscovery.discover()
}

@MainActor
@Suite struct HostStartLoggingTests {
    private func make(host: String, issue: ServerStartIssue? = nil, tlsFiles: Bool = false) throws -> (HostController, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("host-start-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if tlsFiles { for f in ["server.crt", "server.key"] { try Data("x".utf8).write(to: dir.appendingPathComponent(f)) } }
        let settings = HostSettings(
            host: host, tlsDirectory: dir, receiverDirectory: dir, logFile: dir.appendingPathComponent("session.log"),
            mediaLogFile: dir.appendingPathComponent("media.log"), appLogFile: dir.appendingPathComponent("app.jsonl"),
            hostIssue: issue)
        let controller = HostController(
            settings: settings, makeServer: { _, _, _ in FakeServer() },
            makeEngine: { _, _, _, _ in FakeEngine() },
            pickDisplay: { DisplayTargetChoice(displayID: 7, width: 1024, height: 768) }, onUpdate: { _, _ in })
        return (controller, dir.appendingPathComponent("app.jsonl"))
    }

    private func appLog(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    @Test func noLocalNetworkShowsTheErrorAndLogsWithoutBinding() async throws {
        let (h, log) = try make(host: "", issue: .noLocalNetwork)
        await h.start()
        #expect(h.status == .failed(.noLocalNetwork))
        #expect(appLog(log).contains("\"server_start_failed\"") && appLog(log).contains("NO_LOCAL_NETWORK"))
        #expect(ServerStartIssue.noLocalNetwork.message(.ptBR).contains("Sem rede local"))
    }

    @Test func invalidBindLogsTheCodeButNeverTheIP() async throws {
        let (h, log) = try make(host: "203.0.113.9")
        await h.start()
        guard case .failed(.invalidBind) = h.status else { Issue.record("status: \(h.status)"); return }
        let text = appLog(log)
        #expect(text.contains("\"server_start_failed\"") && text.contains("INVALID_BIND"))
        #expect(!text.contains("203.0.113.9"))
    }

    @Test func missingTLSFilesAreLogged() async throws {
        guard let ip = lanIP() else { return }
        let (h, log) = try make(host: ip)
        await h.start()
        #expect(appLog(log).contains("TLS_REQUIRED"))
        #expect(!appLog(log).contains(ip))
    }

    @Test func successLogsServerStartedWithoutTheIP() async throws {
        guard let ip = lanIP() else { return }
        let (h, log) = try make(host: ip, tlsFiles: true)
        await h.start()
        guard case .running = h.status else { Issue.record("status: \(h.status)"); return }
        #expect(appLog(log).contains("\"server_started\""))
        #expect(!appLog(log).contains(ip))
    }
}

private func jsonString(_ s: String) -> String {
    let data = try! JSONSerialization.data(withJSONObject: [s], options: [])
    let arr = String(decoding: data, as: UTF8.self)
    return String(arr.dropFirst().dropLast())
}

@Suite struct HostSettingsTLSDirectoryTests {
    /// Sem fallback: o diretório TLS é sempre o do AppPaths, exista ou não certificado nele.
    @Test func standardAlwaysUsesAppPathsTLSDirectory() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("hs-\(UUID().uuidString)")
        let paths = AppPaths(bundleID: "a.b", appName: "X", home: home)
        let s = HostSettings.standard(baseDir: home, paths: paths, hostOverride: "192.0.2.1")
        #expect(s.tlsDirectory == paths.tlsDirectory)
    }
}
