import AppKit
import MonitorCore
import MonitorHost

extension AppDelegate {
    func buildMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setGlyph(.idle, on: item)
        menu.autoenablesItems = false   // a habilitação vem de MenuPresentation, não da responder chain
        menu.delegate = self
        for line in [serverLineItem, sessionLineItem, pinLineItem, certLineItem, monitorLineItem] {
            line.isEnabled = false
            menu.addItem(line)
        }
        for action in [monitorHelpItem, monitorFixItem] {
            action.target = self
            action.isHidden = true
            menu.addItem(action)
        }
        monitorLineItem.isHidden = true
        bringWindowsItem.target = self
        bringWindowsItem.isEnabled = false
        menu.addItem(bringWindowsItem)
        menu.addItem(.separator())
        for action in [approveItem, rejectItem, pairItem, stopItem] {
            action.target = self
            menu.addItem(action)
        }
        menu.addItem(.separator())
        devicesItem.submenu = NSMenu()
        menu.addItem(devicesItem)
        menu.addItem(.separator())
        loginItem.target = self
        menu.addItem(loginItem)
        preferencesItem.target = self
        menu.addItem(preferencesItem)
        firstStepsItem.target = self
        menu.addItem(firstStepsItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: Self.tr(.menuQuit), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    /// P44/F-GP3: tag icon per state, template (the system tints it), with an accessibility description.
    private func setGlyph(_ glyph: StatusGlyph, on item: NSStatusItem) {
        guard let button = item.button else { return }
        // F-GP3: the Tagpane tag drawn in code (template), with a small variation per state.
        let description = glyph.accessibilityDescription(Self.tr)
        button.image = TagGlyphImage.image(for: glyph, accessibilityDescription: description)
        button.title = ""
        button.setAccessibilityLabel(description)
        button.toolTip = description
    }

    func apply(_ m: MenuPresentation) {
        // P32: roda a cada 0,25 s; só toca no que mudou (senão o menu aberto pisca e o clique falha).
        let changed = m.changes(from: lastApplied)
        lastApplied = m
        if changed.contains(.serverLine) { serverLineItem.title = m.serverLine }
        if changed.contains(.sessionLine) { sessionLineItem.title = m.sessionLine }
        if changed.contains(.pin) {
            pinLineItem.title = m.pinLine
            pinLineItem.isHidden = !m.pinVisible
        }
        if changed.contains(.certificate) {
            certLineItem.title = m.certificateLine ?? ""
            certLineItem.isHidden = m.certificateLine == nil
        }
        if changed.contains(.monitor) {
            monitorLineItem.title = m.monitorLine ?? ""
            monitorLineItem.isHidden = m.monitorLine == nil
            monitorHelpItem.isHidden = !m.canShowMonitorHelp
            monitorFixItem.isHidden = m.fixableDisplayID == nil
        }
        if changed.contains(.bringWindows) { bringWindowsItem.isEnabled = m.canBringWindows }
        if changed.contains(.glyph), let statusItem { setGlyph(m.glyph, on: statusItem) }
        if changed.contains(.approve) { approveItem.isEnabled = m.canApprove }
        if changed.contains(.reject) { rejectItem.isEnabled = m.canReject }
        if changed.contains(.pair) { pairItem.isEnabled = m.canPairNew }
        if changed.contains(.devices) { rebuildDevicesMenu(m) }
        let login = LoginItemPresentation.make(systemState.snapshot().login, strings: Self.tr)
        if loginItem.title != login.title { loginItem.title = login.title }
        let loginState: NSControl.StateValue = login.checked ? .on : .off
        if loginItem.state != loginState { loginItem.state = loginState }
        if changed.contains(.stop) { stopItem.isEnabled = m.canStopSession }
    }

    private func rebuildDevicesMenu(_ m: MenuPresentation) {
        guard let submenu = devicesItem.submenu else { return }
        submenu.removeAllItems()
        submenu.autoenablesItems = false
        if let empty = m.devicesEmptyLine {
            let item = NSMenuItem(title: empty, action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
            return
        }
        for device in m.devices {
            let entry = NSMenuItem(title: device.title, action: nil, keyEquivalent: "")
            let detail = NSMenu()
            detail.autoenablesItems = false
            if let connected = device.connectedLine {
                // F-GP3b: the green dot sits beside the title; the detail line stays legible (full-contrast text).
                let mark = NSMenuItem(title: connected, action: nil, keyEquivalent: "")
                mark.attributedTitle = NSAttributedString(
                    string: connected, attributes: [.foregroundColor: NSColor.labelColor, .font: NSFont.menuFont(ofSize: 0)])
                detail.addItem(mark)
                entry.image = ConnectedDotImage.make()
            }
            let last = NSMenuItem(title: device.lastAccessLine, action: nil, keyEquivalent: "")
            last.isEnabled = false
            detail.addItem(last)
            let touch = NSMenuItem(title: m.touchControlLabel, action: #selector(toggleTouchControl(_:)), keyEquivalent: "")
            touch.target = self
            touch.representedObject = device.deviceId
            touch.state = device.touchAllowed ? .on : .off
            detail.addItem(touch)
            let forget = NSMenuItem(title: m.forgetLabel, action: #selector(forgetDevice(_:)), keyEquivalent: "")
            forget.target = self
            forget.representedObject = device.deviceId
            detail.addItem(forget)
            entry.submenu = detail
            submenu.addItem(entry)
        }
    }

    @objc private func forgetDevice(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        confirmAndForget(deviceId: id)
    }
}
