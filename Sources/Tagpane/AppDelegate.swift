import AppKit
import MonitorCore
import MonitorHost
import MonitorMedia

// Barra de menus (S07): status do servidor e da sessão, PIN, Aprovar, Recusar, Novo PIN, Encerrar e Sair.
// main.swift roda no main actor; o AppDelegate é @MainActor.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// UI language, read from the system once at launch.
    static let tr = Strings.current
    var statusItem: NSStatusItem?
    var host: HostController?
    private var networkWatcher: NetworkWatcher?
    private var powerObserver: PowerObserver?
    private var tickTimer: Timer?
    let serverLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let sessionLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let pinLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let certLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let monitorLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let monitorHelpItem = NSMenuItem(title: MonitorStatus.helpTitle(AppDelegate.tr), action: #selector(showMonitorHelp), keyEquivalent: "")
    let monitorFixItem = NSMenuItem(title: MonitorStatus.fixTitle(AppDelegate.tr), action: #selector(fixMonitorResolution), keyEquivalent: "")
    let bringWindowsItem = NSMenuItem(title: AppDelegate.tr(.menuBringWindows), action: #selector(bringWindows), keyEquivalent: "")
    private let windowMover = WindowMover(gateway: SystemAccessibilityGateway(), logFile: AppDelegate.paths.appLog)
    private let disconnectNotifier = DisconnectNotifier()
    // Touch control from the iPad; the guard keeps it away from Tagpane's own menu, alerts and windows.
    private let ownUI: OwnUIGuard
    private let inputInjector: RemoteInputInjector
    let menu: NSMenu
    override init() {
        let ownUI = OwnUIGuard()
        self.ownUI = ownUI
        let menu = NSMenu()
        self.menu = menu
        let dismisser = MenuDismisser(menu: menu)
        // With the menu open every gesture is refused; a tap closes it, so the iPad is not stuck until someone
        // reaches the Mac's mouse. Closing chooses no item.
        inputInjector = RemoteInputInjector(allows: { ownUI.allows(x: $0, y: $1) }, onRefusedClick: {
            if ownUI.canDismissMenu { dismisser.dismiss() }
        })
        super.init()
    }
    private var monitorStatus: MonitorStatus = .ready
    private var monitorCheckedAt = Date.distantPast
    private lazy var monitorIdentity = MonitorIdentityStore(file: Self.paths.monitorFile)
    private var monitorRefresh: MonitorRefreshCoordinator?
    private var screenObserver: NSObjectProtocol?
    let approveItem = NSMenuItem(title: AppDelegate.tr(.menuApprove), action: #selector(approve), keyEquivalent: "")
    let rejectItem = NSMenuItem(title: AppDelegate.tr(.menuReject), action: #selector(reject), keyEquivalent: "")
    let pairItem = NSMenuItem(title: AppDelegate.tr(.menuPairNew), action: #selector(pairNewDevice), keyEquivalent: "")
    let devicesItem = NSMenuItem(title: AppDelegate.tr(.menuDevices), action: nil, keyEquivalent: "")
    let loginItem = NSMenuItem(title: AppDelegate.tr(.menuLoginStart), action: #selector(toggleLoginItem), keyEquivalent: "")
    let preferencesItem = NSMenuItem(title: AppDelegate.tr(.menuPreferences), action: #selector(showPreferences), keyEquivalent: ",")
    let firstStepsItem = NSMenuItem(title: AppDelegate.tr(.menuFirstSteps), action: #selector(showFirstSteps), keyEquivalent: "")
    private let loginController = LoginItemController()
    /// Login-item status and Screen Recording permission, re-read only on events (never on the 0.25 s tick).
    let systemState = SystemStateCache(gateway: LiveSystemStateGateway())
    private let preferencesModel = PreferencesModel()
    private lazy var windows = PreferencesWindows(model: preferencesModel)
    private static let firstStepsSeenKey = "firstStepsSeen"
    /// The user chose "Parear novo iPad…"; the PIN line stays hidden until then.
    private var pairingRequested = false
    /// F-GP3b: the user confirmed replacing the connected iPad; the PIN is shown as soon as the session finished stopping.
    var pairAfterStop = false
    /// Última apresentação aplicada ao menu (`apply` só toca no que mudou em relação a ela).
    var lastApplied: MenuPresentation?
    let stopItem = NSMenuItem(title: AppDelegate.tr(.menuStop), action: #selector(stopSession), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        do { do { try Self.paths.migrateLegacyData() } catch { FileHandle.standardError.write(Data("legacy data migration failed (will retry next launch): \(error)\n".utf8)) }; try Self.paths.prepare() } catch { FileHandle.standardError.write(Data("failed to prepare \(Self.paths.dataDirectory.path): \(error)\n".utf8)) }
        Self.logWebRTCStartup()
        Self.logScreenRecordingProbe()

        disconnectNotifier.onBringWindows = { [weak self] in self?.bringWindows() }
        disconnectNotifier.prepare()
        let host = HostController(
            settings: .standard(
                baseDir: Self.baseDir, paths: Self.paths, hostOverride: LANDiscovery.hostOverride(arguments: CommandLine.arguments)),
            // P53b: after 30 s without the iPad, offer to bring the windows back (only if some are on its display).
            windowsOnTarget: { [weak self] in await self?.windowsOnIPadDisplay() ?? nil },
            onDisconnectNotice: { [weak self] in self?.disconnectNotifier.post() },
            onInput: { [inputInjector] in inputInjector.handle($0) },
            onInputDiscarded: { [inputInjector] in inputInjector.discardPending() },
            isInputTrusted: { [windowMover] in windowMover.isTrusted },
            requestInputAccess: { [windowMover] in _ = windowMover.requestAccess() }
        ) { [weak self] status, state in
            self?.refresh(status: status, state: state)
        }
        self.host = host
        preferencesModel.onToggleLogin = { [weak self] in self?.toggleLoginItem() }
        preferencesModel.onOpenScreenRecordingSettings = { Self.openScreenRecordingSettings() }
        // Preferences / First steps gaining focus (e.g. back from System Settings) re-reads the system state once.
        windows.onFocus = { [weak self] in self?.systemState.invalidate(); self?.refresh() }
        preferencesModel.onFixMonitor = { [weak self] id in self?.fixMonitor(displayID: id) }
        preferencesModel.onForget = { [weak self] id in self?.confirmAndForget(deviceId: id) }
        preferencesModel.onShowFirstSteps = { [weak self] in self?.showFirstSteps() }
        preferencesModel.onPairNew = { [weak self] in self?.pairNewDevice() }
        preferencesModel.tlsDirectory = Self.paths.tlsDirectory
        preferencesModel.onExportCA = { [weak self] in self?.exportCA() }
        let coordinator = MonitorRefreshCoordinator(
            invalidate: { [weak self] in self?.monitorCheckedAt = .distantPast },
            refresh: { [weak self] in self?.refresh() },
            schedule: { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) } })
        monitorRefresh = coordinator
        // R-M5 I3: HDMI plugged/unplugged or the mode changed: the icon follows without opening the menu.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { coordinator.screenParametersDidChange() } }
        refresh()
        showFirstStepsIfNeeded()
        // Relógio do pareamento (timeout de aprovação, parada, PIN expirado): 4 vezes por segundo.
        // Modo `.common`: com o menu aberto o run loop está em tracking e um timer `.default` não dispararia.
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { host.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
        Task { await host.start() }
        let watcher = NetworkWatcher { [weak host] in await host?.networkDidChange() }
        watcher.start()
        networkWatcher = watcher
        let power = PowerObserver(onSleep: { [weak host] in host?.systemWillSleep() }, onWake: { [weak host] in await host?.systemDidWake() })
        power.start()
        powerObserver = power
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        networkWatcher?.stop()
        powerObserver?.stop()
        guard let host else { return .terminateNow }
        // Fecha o servidor (porta liberada) antes de sair.
        Task {
            await host.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// RC-I1: ao abrir o menu, avança o relógio e reaplica o estado (um PIN vencido não pode aparecer).
    func menuWillOpen(_ menu: NSMenu) {
        ownUI.setMenuOpen(true)
        guard let host else { return }
        host.session.tick()
        systemState.invalidate()
        monitorCheckedAt = .distantPast
        refresh()
    }

    func menuDidClose(_ menu: NSMenu) { ownUI.setMenuOpen(false) }

    /// Every alert goes through here: touch gestures are refused while it is open.
    @discardableResult
    func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        ownUI.alertWillOpen()
        defer { ownUI.alertDidClose() }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    /// Re-reads the displays at most once per second (refresh runs 4 times a second).
    private func currentMonitorStatus() -> MonitorStatus {
        if Date().timeIntervalSince(monitorCheckedAt) >= 1 {
            let (displays, primary) = DisplayEnumerator.current()
            monitorStatus = monitorIdentity.status(displays: displays, primaryID: primary)
            monitorCheckedAt = Date()
        }
        return monitorStatus
    }

    /// Builds the presentation from the host's current state (or the given one) and applies it.
    func refresh(status: ServerStatus? = nil, state: SessionPublicState? = nil) {
        guard let host else { return }
        var m = presentation(host, status ?? host.status, state ?? host.session.publicState())
        if pairAfterStop {
            let phase = (state ?? host.session.publicState()).phase
            if case .running = status ?? host.status {
                if phase == .sourceReady { pairAfterStop = false; showPairingCode() }
            } else {
                pairAfterStop = false
            }
        }
        if pairingRequested, !m.canShowPin {
            // The pairing window ended (request arrived, session started, server stopped): hide the PIN again.
            pairingRequested = false
            m = presentation(host, status ?? host.status, state ?? host.session.publicState())
        }
        apply(m)
        preferencesModel.update(
            login: systemState.snapshot().login, permission: systemState.snapshot().permission,
            monitor: currentMonitorStatus(), devices: host.session.deviceList(),
            server: status ?? host.status, canPairNew: m.canPairNew,
            connectedDeviceId: (state ?? host.session.publicState()).activeDeviceId)
    }

    /// P45: first run, or at launch while the permission or the monitor is missing. The first run also turns
    /// "Iniciar com o macOS" on (the plan's default; macOS may still ask for approval).
    private func showFirstStepsIfNeeded() {
        let defaults = UserDefaults.standard
        let seen = defaults.bool(forKey: Self.firstStepsSeenKey)
        guard FirstSteps.shouldShow(
            alreadySeen: seen, permission: systemState.snapshot().permission, monitor: currentMonitorStatus(),
            deviceCount: host?.session.deviceList().count ?? 0)
        else { return }
        if !seen {
            defaults.set(true, forKey: Self.firstStepsSeenKey)
            if case .failed(let message) = loginController.enable() {
                FileHandle.standardError.write(Data("login item: \(message)\n".utf8))
            }
            systemState.invalidate()
            refresh()
        }
        windows.showFirstSteps()
    }

    @objc private func showPreferences() {
        systemState.invalidate()
        windows.showPreferences()
        refresh()
    }
    @objc private func showFirstSteps() { windows.showFirstSteps() }

    private static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func presentation(_ host: HostController, _ status: ServerStatus, _ state: SessionPublicState) -> MenuPresentation {
        MenuPresentation.make(
            server: status, session: state, sendFps: host.sendFps,
            devices: host.session.deviceList(), pairingRequested: pairingRequested,
            monitor: currentMonitorStatus(), screenPermissionDenied: systemState.snapshot().permission != .granted,
            strings: Self.tr)
    }

    @objc private func toggleLoginItem() {
        if case .failed(let message) = loginController.toggle() {
            FileHandle.standardError.write(Data("login item: \(message)\n".utf8))
        }
        systemState.invalidate()
        refresh()
    }

    @objc private func fixMonitorResolution() {
        guard let id = lastApplied?.fixableDisplayID else { return }
        fixMonitor(displayID: id)
    }
    private func fixMonitor(displayID id: UInt32) {
        monitorCheckedAt = .distantPast   // the screens may have changed since the menu was built
        do {
            // A stale ID changes nothing; the refresh below updates the menu either way.
            _ = try DisplayResolutionFixer.fix(
                displayID: id, ifStillCorrectable: currentMonitorStatus(), using: CoreGraphicsDisplayModeSwitcher())
        } catch {
            let alert = NSAlert()
            alert.messageText = Self.tr(.fixFailedTitle)
            alert.informativeText = error.message(Self.tr)
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            runAlert(alert)
        }
        // The CG change settles a moment later: a second refresh follows (R-M5 I3).
        if let monitorRefresh { monitorRefresh.monitorFixApplied() } else { monitorCheckedAt = .distantPast; refresh() }
    }
    /// Bounds of the iPad display and visible frame of the main one (both in the global top-left space), or nil
    /// for the source when the target display does not exist.
    private func windowGeometry() -> (source: DisplayRect?, destination: DisplayRect)? {
        let (displays, primaryID) = DisplayEnumerator.current()
        guard let main = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == primaryID
        }) else { return nil }
        let v = main.visibleFrame
        let destination = WindowRelocation.topLeftFrame(
            cocoa: DisplayRect(x: v.origin.x, y: v.origin.y, width: v.width, height: v.height),
            primaryHeight: main.frame.height)
        let source = (try? DisplayTarget.pickExtended(displays: displays, primaryID: primaryID))
            .flatMap { choice in displays.first { $0.id == choice.displayID }?.bounds }
        return (source, destination)
    }

    /// For the disconnect notice: nil when Accessibility is missing (unknown), else whether windows are on the iPad display.
    /// Geometry is read on the main actor; the Accessibility scan runs in the background (it can block on a hung app).
    private func windowsOnIPadDisplay() async -> Bool? {
        guard let g = windowGeometry() else { return nil }
        let mover = windowMover
        return await Task.detached { mover.pendingCount(from: g.source, to: g.destination).map { $0 > 0 } }.value
    }

    /// Menu item and notification button. Without Accessibility it asks for it (a user action) and explains where to enable it.
    @objc private func bringWindows() {
        guard let g = windowGeometry() else { return }
        if !windowMover.isTrusted { windowMover.requestAccess() }
        let text = WindowMoveMessage.make(windowMover.moveWindows(from: g.source, to: g.destination), strings: Self.tr)
        let alert = NSAlert()
        alert.messageText = text.title
        alert.informativeText = text.message
        alert.addButton(withTitle: "OK")
        runAlert(alert)
    }

    @objc private func approve() { _ = host?.session.approve() }
    @objc private func reject() { _ = host?.session.reject() }

    func showPairingCode() {
        guard let host else { return }
        // A fresh PIN every time, so the 5-minute validity starts now.
        guard case .success = host.session.renewPin() else { return }
        pairingRequested = true
        refresh()
        // The click closed the menu; reopen it right away, with the PIN already visible (no second click). The status
        // item's button `performClick` opens the attached menu the same way a real click does and keeps the menu
        // delegate, tracking and VoiceOver behavior (`menu.popUp` would detach it from the status item). Deferred one
        // run-loop turn so the closing menu finishes tracking first.
        DispatchQueue.main.async { [weak self] in self?.statusItem?.button?.performClick(nil) }
    }

    @objc private func stopSession() { host?.userEndedSession(); host?.session.stopSession() }
}
