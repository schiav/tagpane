extension SessionController.State {
    // MARK: Encerramento (único e idempotente, §8)

    mutating func beginStop(
        _ reason: SignalReason, fromReceiver: Bool, socketGone: Bool, _ t: Int,
        _ fx: inout Controller.Effects, _ c: Controller
    ) {
        // Only a replacement or a lost socket hands the source to the waiting resume; anything else
        // (user stop, revocation, timeout...) refuses it with the same reason, even while the old
        // session is already stopping (F-RM4/S1: the user's "Parar" during a takeover is honoured).
        if let p = parkedResume, reason != .replaced, reason != .connectionLost {
            parkedResume = nil
            fail(p.socketID, reason, &fx)
            fx.changed = true
        }
        if phase == .stopping { return }
        let pendingID = pendingEntryID()
        if phase == .idle, source == nil, activeID == nil, pendingID == nil { return }
        let activeEntryID = activeID
        let sessionID = activeEntryID.flatMap { entries[$0]?.sessionID }

        if let pid = pendingID {
            _ = pairing.reject(socketID: pid)
            fail(pid, reason, &fx)
        }
        if let aid = activeEntryID, var entry = entries[aid] {
            entry.state = .ended
            if let sessionID { entry.stopped.append(sessionID) }
            entries[aid] = entry
            if !fromReceiver, !socketGone, let sessionID {
                let conn = entry.conn
                fx.actions.append { conn.send(text: SignalOutbound.stop(sessionId: sessionID, reason: reason)) }
            }
        }
        pairing.endSession(sessionID)
        // Gestures still queued belong to the session that is ending.
        if activeEntryID != nil { c.onInputDiscarded() }
        let gestures = activeEntryID.flatMap { entries[$0]?.gestures } ?? 0
        if let aid = activeEntryID, !socketGone { closeNormally(aid, &fx) }
        negotiationDeadline = nil
        setPhase(.stopping, &fx)
        stopDeadline = t + c.stopWait
        lastError = reason == .userStop ? nil : SessionErrorInfo(code: reason, message: SignalOutbound.publicMessage(reason))
        fx.log(reason == .userStop ? .info : .warn, "stop", phase, code: reason,
               details: ["fromReceiver": "\(fromReceiver)", "socketGone": "\(socketGone)", "gestures": "\(gestures)"])
        activeID = nil
        fx.changed = true
    }

    mutating func finishStop(_ t: Int, _ fx: inout Controller.Effects, _ c: Controller) {
        guard phase == .stopping else { return }
        stopDeadline = nil
        fx.changed = true
        // A resume waited for this stop: the source stays and the new socket takes over directly.
        if let p = parkedResume {
            parkedResume = nil
            if let e = entries[p.socketID], !e.closing, !e.gone, source != nil,
                devices.list.contains(where: { $0.deviceId == p.deviceId })
            {
                setPhase(.sourceReady, &fx)
                let conn = e.conn
                fx.actions.append { conn.markHello() }
                return activateTrusted(p.socketID, deviceId: p.deviceId, userAgent: p.userAgent, t, &fx, c)
            }
            if let e = entries[p.socketID], !e.closing, !e.gone { fail(p.socketID, .deviceRevoked, &fx) }
        }
        source = nil
        setPhase(.idle, &fx)
    }

    mutating func tick(_ t: Int, _ fx: inout Controller.Effects, _ c: Controller) {
        let pendingID = pendingEntryID()
        let timedOut = pairing.tick()
        if timedOut, let pendingID {
            fx.log(.warn, "approval-timeout", phase, code: .timeout)
            fail(pendingID, .timeout, &fx)
        }
        // RC-I1: a transição PIN ativo → expirado também é mudança para a UI.
        if timedOut || (pinPublished && pairing.activePIN == nil) { fx.changed = true }
        if phase == .negotiating, let d = negotiationDeadline, t >= d {
            beginStop(.timeout, fromReceiver: false, socketGone: false, t, &fx, c)
        }
        if phase == .stopping, let d = stopDeadline, t >= d {
            fx.log(.warn, "renderer-stop-timeout", phase)
            finishStop(t, &fx, c)
        }
    }
}
