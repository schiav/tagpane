import AppKit
import MonitorCore
import MonitorHost

extension AppDelegate {
    /// Reveals a COPY of the public CA certificate in Finder (for AirDrop), in a folder of its own: the TLS folder
    /// also holds `server.key`, so it is never revealed (R-M5 L1). The source is validated before copying (L2).
    func exportCA() {
        let file = NetworkPreferences.caFile(in: Self.paths.tlsDirectory)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let exportDir = caches.appendingPathComponent("com.schiav.tagpane/export", isDirectory: true)
        do {
            let copy = try CAExport.export(source: file, exportDirectory: exportDir)
            NSWorkspace.shared.activateFileViewerSelecting([copy])
        } catch {
            let alert = NSAlert()
            alert.messageText = Self.tr(.exportCAFailedTitle)
            alert.informativeText = Self.tr(.exportCAFailedMessage, error)
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            runAlert(alert)
        }
    }

    @objc func showMonitorHelp() {
        let alert = NSAlert()
        alert.messageText = Self.tr(.monitorMissing)
        alert.informativeText = MonitorStatus.helpMessage(Self.tr)
        alert.addButton(withTitle: "OK")
        runAlert(alert)
    }

    /// Devices > (device) > Allow touch control.
    @objc func toggleTouchControl(_ sender: NSMenuItem) {
        guard let host, let id = sender.representedObject as? String else { return }
        if host.setTouchControl(deviceId: id, allowed: sender.state != .on) == .needsAccessibility {
            let alert = NSAlert()
            alert.messageText = Self.tr(.accessibilityTitle)
            alert.informativeText = Self.tr(.touchAccessibilityMessage)
            alert.addButton(withTitle: "OK")
            runAlert(alert)
        }
        refresh()
    }

    @objc func pairNewDevice() {
        guard let host else { return }
        if lastApplied?.pairNeedsConfirmation == true {
            // F-GP3b: a session is active; pairing another iPad ends it, so ask first.
            let text = PairReplaceConfirmation.make(strings: Self.tr)
            let alert = NSAlert()
            alert.messageText = text.message
            alert.alertStyle = .warning
            alert.addButton(withTitle: text.confirmButton)
            alert.addButton(withTitle: text.cancelButton)
            guard runAlert(alert) == .alertFirstButtonReturn else { return }
            // Like "Parar" (the server keeps running); the code appears once the session reached `sourceReady`.
            pairAfterStop = true
            host.userEndedSession()
            host.session.stopSession()
            refresh()
            return
        }
        showPairingCode()
    }

    func confirmAndForget(deviceId id: String) {
        guard let host,
              let device = host.session.deviceList().first(where: { $0.deviceId == id }) else { return }
        let text = ForgetConfirmation.make(label: device.label, strings: Self.tr)
        let alert = NSAlert()
        alert.messageText = text.title
        alert.informativeText = text.message
        alert.alertStyle = .warning
        alert.addButton(withTitle: text.confirmButton)
        alert.addButton(withTitle: text.cancelButton)
        guard runAlert(alert) == .alertFirstButtonReturn else { return }
        host.userEndedSession()
        _ = host.session.revokeDevice(deviceId: id)
        refresh()
    }
}
