import Foundation

extension SessionController {
    // MARK: Mensagens

    /// Amostra do receptor em texto (só números e o nome do codec/ICE, que já vêm limitados pelo parse).
    static func describe(_ x: StatsSample) -> [String: String] {
        func n(_ v: Double?) -> String { v.map { String($0) } ?? "null" }
        return [
            "videoWidth": "\(x.videoWidth)", "videoHeight": "\(x.videoHeight)", "framesDecoded": n(x.framesDecoded),
            "framesDropped": n(x.framesDropped), "bytesReceived": n(x.bytesReceived), "packetsLost": n(x.packetsLost),
            "fps": n(x.fps), "codec": x.codec ?? "null", "iceState": x.iceState,
        ]
    }
}

extension SessionController.State {
    mutating func handleMessage(_ raw: String, from id: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller) {
        guard var entry = entries[id], !entry.closing, !entry.gone else { return }
        var gesture: (sessionID: String, input: RemoteInput)?
        if entry.state == .session, raw.utf8.count <= RemoteInput.maxMessageBytes,
            case .success(.input(let sid, let input)) = SignalProtocol.parse(raw)
        {
            if usesInputBudget(id, entry) {
                guard entries[id]?.inputFloodLimiter.allow(now: t) == true else { return fail(id, .rateLimited, &fx) }
                return handleInput(id, sessionID: sid, input, t, &fx, c)
            }
            gesture = (sid, input)
        }
        let allowed = entry.limiter.allow(now: t)
        entries[id] = entry
        guard allowed else { return fail(id, .rateLimited, &fx) }
        // Within the signaling limit a well formed gesture is never an error; `handleInput` drops it.
        if let gesture { return handleInput(id, sessionID: gesture.sessionID, gesture.input, t, &fx, c) }

        let msg: SignalMessage
        switch SignalProtocol.parse(raw) {
        case .failure(let code): return fail(id, code, &fx)
        case .success(let m): msg = m
        }

        switch entry.state {
        case .new:
            handleFirstMessage(id, entry, msg, t, &fx, c)
        case .pending:
            fail(id, .badMessage, &fx)
        case .ended:
            return
        case .session:
            handleSessionMessage(id, entry, msg, t, &fx, c)
        }
    }

    private mutating func handleFirstMessage(
        _ id: String, _ entry: Controller.Entry, _ msg: SignalMessage, _ t: Int, _ fx: inout Controller.Effects,
        _ c: Controller
    ) {
        if parkedResume?.socketID == id { return fail(id, .badMessage, &fx) }
        // P32: página antiga no iPad. Antes de gastar PIN ou checar credencial (não conta no limitador).
        if let expected = c.receiverVersion {
            let caps: ReceiverCapabilities?
            switch msg {
            case .pairRequest(_, let k, _), .resume(_, _, let k): caps = k
            default: caps = nil
            }
            if let caps, caps.receiverVersion != expected {
                fx.log(.info, "receiver-outdated", phase, code: .receiverOutdated,
                    details: ["receiverVersion": caps.receiverVersion ?? "absent"])
                return fail(id, .receiverOutdated, &fx)
            }
        }
        if case .resume(let deviceId, let token, let caps) = msg {
            return handleResume(id, deviceId: deviceId, token: token, caps: caps, t, &fx, c)
        }
        guard case .pairRequest(let pin, let caps, let remember) = msg else {
            let ctx = orderContext(entry)
            if case .failure(let code) = SignalProtocol.checkOrder(ctx, msg) { return fail(id, code, &fx) }
            return fail(id, .authFailed, &fx)
        }
        switch pairing.submit(socketID: id, ip: entry.conn.ip, candidate: pin) {
        case .failure(let code):
            // B4: IP de origem (nunca o PIN tentado) para rastrear quem chuta PIN.
            fx.log(.warn, "pair-failed", phase, code: code, details: ["ip": entry.conn.ip])
            fail(id, code, &fx)
        case .success:
            entries[id]?.state = .pending
            entries[id]?.userAgent = Controller.sanitizeUserAgent(caps.userAgent)
            entries[id]?.remember = remember
            let conn = entry.conn
            fx.actions.append { conn.markHello() }
            fx.actions.append { conn.send(text: SignalOutbound.pairPending()) }
            // Nunca o token nem o PIN.
            fx.log(.info, "pair-pending", phase, details: [
                "remember": remember ? "true" : "false", "receiverVersion": caps.receiverVersion ?? "absent",
            ])
            fx.changed = true
        }
    }

    private mutating func handleSessionMessage(
        _ id: String, _ entry: Controller.Entry, _ msg: SignalMessage, _ t: Int, _ fx: inout Controller.Effects,
        _ c: Controller
    ) {
        let outcome: OrderOutcome
        switch SignalProtocol.checkOrder(orderContext(entry), msg) {
        case .failure(let code): return fail(id, code, &fx)
        case .success(let o): outcome = o
        }
        let validSession: Bool
        if let sid = msg.sessionId, case .success = pairing.validateSession(socketID: id, sessionID: sid) {
            validSession = true
        } else {
            validSession = false
        }
        var isStop = false
        if case .stop = msg { isStop = true }
        if !validSession, !isStop { return fail(id, .authFailed, &fx) }
        switch msg {
        case .stop(_, let reason):
            if outcome != .idempotent, validSession {
                beginStop(reason, fromReceiver: true, socketGone: false, t, &fx, c)
            }
            closeNormally(id, &fx)
        case .receiverReady(let sid):
            entries[id]?.receiverReady = true
            fx.log(.info, "receiver-ready", phase)
            let hook = c.onReady
            fx.actions.append { hook(sid) }
        case .answer(let sid, let sdp):
            onAnswer(id, sessionID: sid, sdp: sdp, t, &fx, c)
        case .playing(_, let width, let height):
            handlePlaying(id, entry, width: width, height: height, &fx, c)
        case .stats(_, let sample):
            if entries[id]?.statsGate.allow(now: t) == true {
                fx.log(.info, "receiver-stats", phase, details: Controller.describe(sample))
            }
        case .pairRequest, .resume, .input:
            fail(id, .badMessage, &fx)
        }
    }

    private mutating func handlePlaying(
        _ id: String, _ entry: Controller.Entry, width: Int, height: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) {
        guard entries[id]?.playing == false else { return }
        entries[id]?.playing = true
        fx.log(.info, "playing", phase, details: ["width": "\(width)", "height": "\(height)"])
        if phase == .negotiating {
            negotiationDeadline = nil
            setPhase(.streaming, &fx)
            fx.changed = true
            if let deviceId = entry.deviceId, devices.allowsTouch(deviceId: deviceId) {
                let conn = entry.conn, available = c.inputAvailable
                // Without Accessibility the events would vanish silently: do not offer touch at all.
                fx.actions.append {
                    if available() { conn.send(text: SignalOutbound.inputState(enabled: true)) }
                }
            }
        }
    }

    mutating func sendOffer(
        sessionID: String, sdp: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) -> Result<Void, SignalReason> {
        guard phase == .negotiating, let aid = activeID, let entry = entries[aid], entry.state == .session,
            entry.sessionID == sessionID
        else { return .failure(.authFailed) }
        guard entry.receiverReady, !entry.offerSent, !entry.closing else { return .failure(.badMessage) }
        let summary: SdpSummary
        switch SdpInfo.validateOffer(sdp, fallbackProfileLevelID: c.fallbackProfile) {
        case .failure(let code):
            fx.log(.warn, "offer-rejected", phase, code: code)
            beginStop(code, fromReceiver: false, socketGone: false, t, &fx, c)
            return .failure(code)
        case .success(let s): summary = s
        }
        let conn = entry.conn
        fx.actions.append { conn.send(text: SignalOutbound.offer(sessionId: sessionID, sdp: sdp)) }
        entries[aid]?.offerSent = true
        // O prazo de negociação passa a contar do offer (como a POC).
        negotiationDeadline = c.negotiationTimeout.map { t + $0 }
        var details = summary.logDetails
        details["chars"] = "\(sdp.utf16.count)"
        fx.log(.info, "offer-sent", phase, details: details)
        return .success(())
    }

    mutating func onAnswer(
        _ id: String, sessionID: String, sdp: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) {
        let allowed = [CodecSelection.constrainedBaseline] + (c.fallbackProfile.map { [$0.lowercased()] } ?? [])
        switch SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: allowed) {
        case .failure(let code):
            var details: [String: String] = [:]
            if case .success(let s) = SdpInfo.summary(of: sdp) { details = s.logDetails }
            fx.log(.warn, "answer-rejected", phase, code: code, details: details)
            beginStop(code, fromReceiver: false, socketGone: false, t, &fx, c)
        case .success(let h264):
            entries[id]?.answered = true
            var details = ["payloadType": "\(h264.payloadType)", "profile-level-id": h264.profileLevelID,
                           "packetization-mode": "\(h264.packetizationMode)"]
            if case .success(let s) = SdpInfo.summary(of: sdp) { details = details.merging(s.logDetails) { a, _ in a } }
            fx.log(.info, "answer", phase, details: details)
            let hook = c.onAnswered
            fx.actions.append { hook(sessionID, h264, sdp) }
        }
    }

    private func orderContext(_ e: Controller.Entry) -> OrderContext {
        OrderContext(
            phase: phase == .streaming ? .streaming : .negotiating, sessionId: e.sessionID,
            offerSent: e.offerSent, receiverReady: e.receiverReady, answered: e.answered,
            stoppedSessions: e.stopped)
    }
}
