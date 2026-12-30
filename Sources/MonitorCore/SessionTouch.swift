extension SessionController.State {
    /// Only the streaming session of a device that has, or had in this session, touch control skips the
    /// signaling limit: anyone else flooding `input` must be cut off like any other flood.
    func usesInputBudget(_ id: String, _ entry: Controller.Entry) -> Bool {
        guard phase == .streaming, activeID == id, let deviceId = entry.deviceId else { return false }
        return entry.touchRevoked || devices.allowsTouch(deviceId: deviceId)
    }

    /// Own rate limit. Anything not allowed is dropped, not an error: gestures already in flight when the user
    /// turns the control off are legitimate.
    mutating func handleInput(
        _ id: String, sessionID: String, _ input: RemoteInput, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) {
        guard phase == .streaming, activeID == id,
            let deviceId = entries[id]?.deviceId, devices.allowsTouch(deviceId: deviceId),
            case .success = pairing.validateSession(socketID: id, sessionID: sessionID),
            entries[id]?.inputLimiter.allow(now: t) == true,
            let entry = entries[id], !entry.inputUnavailable
        else { return }
        // Accessibility may be removed mid-session and nothing reports it: the next gesture finds out.
        guard c.inputAvailable() else {
            entries[id]?.inputUnavailable = true
            let conn = entry.conn
            fx.actions.append { conn.send(text: SignalOutbound.inputState(enabled: false)) }
            fx.log(.warn, "input-unavailable", phase, details: ["deviceId": String(deviceId.prefix(8))])
            return
        }
        entries[id]?.gestures += 1
        c.onInput(input)   // under the lock on purpose, see `init`
    }
}
