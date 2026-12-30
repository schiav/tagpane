import Foundation

extension SessionController {
    /// "iPad · iOS 12.5.8" from a sanitized user agent; the generic label when it does not look like iOS.
    static func deviceLabel(userAgent ua: String) -> String {
        let device = ua.contains("iPad") ? "iPad" : (ua.contains("iPhone") ? "iPhone" : nil)
        guard let device, let range = ua.range(of: "OS ") else { return DeviceRegistry.fallbackLabel }
        let version = ua[range.upperBound...].prefix { $0.isNumber || $0 == "_" }.replacingOccurrences(of: "_", with: ".")
        return version.isEmpty ? device : "\(device) · iOS \(version)"
    }

    static func sanitizeUserAgent(_ ua: String) -> String {
        let printable = String(String.UnicodeScalarView(ua.unicodeScalars.filter { $0.value >= 0x20 && $0.value <= 0x7E }))
        let cleaned = printable.filter { !"<>&\"'`".contains($0) }
        return String(cleaned.trimmingCharacters(in: .whitespaces).prefix(120))
    }
}

extension SessionController.State {
    /// `resume` as first message: remembered device, no approval. Failures share the PIN limiter.
    mutating func handleResume(
        _ id: String, deviceId: String, token: String, caps: ReceiverCapabilities, _ t: Int,
        _ fx: inout Controller.Effects, _ c: Controller
    ) {
        guard let entry = entries[id] else { return }
        let ip = entry.conn.ip
        if pairing.isBlocked {
            fx.log(.warn, "resume-failed", phase, code: .rateLimited, details: ["ip": ip])
            return fail(id, .rateLimited, &fx)
        }
        let record: DeviceRecord
        switch devices.verify(deviceId: deviceId, token: token) {
        case .failure(let error):
            let counted = pairing.recordFailure(ip: ip)
            let code: SignalReason = counted == .rateLimited ? .rateLimited : (error == .unknownDevice ? .deviceUnknown : .authFailed)
            fx.log(.warn, "resume-failed", phase, code: code, details: ["ip": ip])
            return fail(id, code, &fx)
        case .success(let r): record = r
        }
        // Authenticated from here on: `BUSY` no longer leaks anything (B5).
        // Same device, old session still open (typically a dropped Wi-Fi): the old one is replaced.
        if let aid = activeID, entries[aid]?.deviceId == record.deviceId, parkedResume == nil,
            phase == .negotiating || phase == .streaming
        {
            parkedResume = Controller.ParkedResume(
                socketID: id, deviceId: record.deviceId, userAgent: Controller.sanitizeUserAgent(caps.userAgent))
            fx.log(.info, "resume-takeover", phase, code: .replaced, details: ["deviceId": String(record.deviceId.prefix(8))])
            return beginStop(.replaced, fromReceiver: false, socketGone: false, t, &fx, c)
        }
        guard phase == .sourceReady else {
            fx.log(.warn, "resume-busy", phase, code: .busy, details: ["deviceId": String(record.deviceId.prefix(8))])
            return fail(id, .busy, &fx)
        }
        activateTrusted(id, deviceId: record.deviceId, userAgent: Controller.sanitizeUserAgent(caps.userAgent), t, &fx, c)
    }

    /// Opens the session of an authenticated remembered device on socket `id` (phase must be SOURCE_READY).
    mutating func activateTrusted(
        _ id: String, deviceId: String, userAgent: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) {
        guard let entry = entries[id] else { return }
        switch pairing.beginTrustedSession(socketID: id) {
        case .failure(let code):
            fx.log(.warn, "resume-busy", phase, code: code, details: ["deviceId": String(deviceId.prefix(8))])
            fail(id, code, &fx)
        case .success(let sessionID):
            _ = devices.markSeen(deviceId: deviceId, ip: entry.conn.ip)
            fx.persistDevices(devices, c)
            var e = entry
            e.state = .session
            e.sessionID = sessionID
            e.deviceId = deviceId
            e.userAgent = userAgent
            entries[id] = e
            activeID = id
            let conn = e.conn
            fx.actions.append { conn.markHello() }
            fx.actions.append { conn.markAuthenticated() }
            fx.actions.append { conn.send(text: SignalOutbound.paired(sessionId: sessionID)) }
            setPhase(.negotiating, &fx)
            negotiationDeadline = c.negotiationTimeout.map { t + $0 }
            fx.log(.info, "resumed", phase, details: ["deviceId": String(deviceId.prefix(8))])
            fx.changed = true
        }
    }

    /// Issues the credential for an approved `remember: true` pairing and sends it once.
    mutating func issueCredential(for id: String, _ fx: inout Controller.Effects, _ c: Controller) {
        guard let entry = entries[id] else { return }
        switch devices.issue(label: Controller.deviceLabel(userAgent: entry.userAgent), ip: entry.conn.ip) {
        case .failure:
            fx.log(.warn, "credential-not-issued", phase, details: ["reason": "limit"])
        case .success(let cred):
            entries[id]?.deviceId = cred.deviceId
            let conn = entry.conn
            let message = SignalOutbound.credential(deviceId: cred.deviceId, token: cred.token.reveal())
            fx.actions.append { conn.send(text: message) }
            fx.persistDevices(devices, c)
            fx.log(.info, "credential-issued", phase, details: ["deviceId": String(cred.deviceId.prefix(8))])
        }
    }
}
