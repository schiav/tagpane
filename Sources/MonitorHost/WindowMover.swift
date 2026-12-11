import AppKit
import ApplicationServices
import MonitorCore

/// One window reported by the accessibility layer, in global top-left coordinates.
public struct AXWindowSnapshot: Equatable, Sendable {
    public var id: Int
    public var pid: Int32
    public var frame: DisplayRect
    public var isMinimized: Bool
    public var isFullScreen: Bool
    public init(id: Int, pid: Int32, frame: DisplayRect, isMinimized: Bool, isFullScreen: Bool) {
        self.id = id; self.pid = pid; self.frame = frame
        self.isMinimized = isMinimized; self.isFullScreen = isFullScreen
    }
}

/// Why a scan runs; decides the per-element AX timeout and the total time budget.
public enum AXScanContext: Equatable, Sendable {
    /// "Trazer janelas": the user is waiting, and slow apps (Chrome/Electron build their AX tree on the first query) need time.
    case userAction
    /// Background probe for the disconnect notice.
    case notificationProbe

    /// Per-element AX messaging timeout, in seconds (the system default is about 6 s).
    public var elementTimeout: Float { self == .userAction ? 2.0 : 1.0 }
    /// Total time budget for one scan, in seconds; apps not reached when it runs out count as a failure.
    public var totalBudget: Double { self == .userAction ? 5.0 : 3.0 }
    public var logName: String { self == .userAction ? "user_action" : "notification_probe" }
}

/// Windows found for one app (count and pid only; never titles).
public struct AXAppScan: Equatable, Sendable {
    public var pid: Int32
    public var windows: Int
    public init(pid: Int32, windows: Int) { self.pid = pid; self.windows = windows }
}

/// Result of one scan: what was found plus whether anything failed, so "error" is never mistaken for "empty".
public struct AXWindowScan: Equatable, Sendable {
    public var windows: [AXWindowSnapshot]
    public var apps: [AXAppScan]
    /// AX failures aggregated as "<attribute>:<AXError raw value>" -> count.
    public var errors: [String: Int]
    public var budgetExceeded: Bool
    public var durationMs: Int
    public init(
        windows: [AXWindowSnapshot] = [], apps: [AXAppScan] = [], errors: [String: Int] = [:],
        budgetExceeded: Bool = false, durationMs: Int = 0
    ) {
        self.windows = windows; self.apps = apps; self.errors = errors
        self.budgetExceeded = budgetExceeded; self.durationMs = durationMs
    }
    public var hadFailures: Bool { !errors.isEmpty || budgetExceeded }
}

/// Accumulates app counts and AX error codes during a scan.
public struct AXScanRecorder: Sendable {
    private var apps: [AXAppScan] = []
    private var errors: [String: Int] = [:]
    public init() {}
    public mutating func app(pid: Int32, windows: Int) { apps.append(AXAppScan(pid: pid, windows: windows)) }
    public mutating func error(attribute: String, code: Int32) { errors["\(attribute):\(code)", default: 0] += 1 }
    public func finish(windows: [AXWindowSnapshot], budgetExceeded: Bool, durationMs: Int) -> AXWindowScan {
        AXWindowScan(windows: windows, apps: apps, errors: errors, budgetExceeded: budgetExceeded, durationMs: durationMs)
    }
}

/// Seam over the Accessibility API so tests never touch the real one or trigger the permission prompt.
public protocol AccessibilityGateway: AnyObject, Sendable {
    /// Silent check; never prompts.
    func isTrusted() -> Bool
    /// Shows the system prompt. Call only from an explicit user action.
    func requestTrust() -> Bool
    /// Scans the apps' windows. Failures (timeouts, AX errors) are reported in the result, not hidden as an empty list.
    func scanWindows(context: AXScanContext) -> AXWindowScan
    /// Applies position and size; returns false if the app refused.
    func apply(_ move: WindowMove) -> Bool
}

public enum WindowMoveResult: Equatable, Sendable {
    case moved(Int)
    case nothingToMove
    /// There were candidates but the apps refused every move.
    case failed(Int)
    case notTrusted
    case sourceDisplayMissing
    /// Nothing was found but some apps failed to answer (timeout/AX error): unknown, not "empty".
    case unreadable
}

/// Text of the alert shown after "Trazer janelas" (pt-BR).
public struct WindowMoveMessage: Equatable, Sendable {
    public let title: String
    public let message: String

    /// Accessibility only lists windows of the current Space.
    static let spacesNote = "\nJanelas em outros Espaços não são movidas."

    public static func make(_ result: WindowMoveResult) -> WindowMoveMessage {
        switch result {
        case .moved(let n):
            WindowMoveMessage(
                title: "Janelas trazidas",
                message: (n == 1 ? "1 janela foi trazida para a tela principal." : "\(n) janelas foram trazidas para a tela principal.")
                    + Self.spacesNote)
        case .failed(let n):
            WindowMoveMessage(
                title: "Não consegui mover as janelas",
                message: (n == 1 ? "Não consegui mover 1 janela." : "Não consegui mover \(n) janelas.") + Self.spacesNote)
        case .nothingToMove:
            WindowMoveMessage(title: "Nada para trazer", message: "Não há janelas na tela do iPad." + Self.spacesNote)
        case .sourceDisplayMissing:
            WindowMoveMessage(
                title: "Monitor 1024 × 768 não encontrado",
                message: "Sem o monitor do iPad não há janelas para trazer. Veja o item Ajuda… do menu.")
        case .unreadable:
            WindowMoveMessage(
                title: "Não consegui ler as janelas",
                message: "Não consegui ler as janelas de alguns apps. Tente de novo.")
        case .notTrusted:
            WindowMoveMessage(
                title: "Precisa da permissão de Acessibilidade",
                message: "Para mover janelas de outros apps o Tagpane precisa da permissão de Acessibilidade. "
                    + "Ative em Ajustes do Sistema › Privacidade e Segurança › Acessibilidade e tente de novo.")
        }
    }
}

/// Brings windows from one display to another. Never prompts by itself: the caller must use
/// `requestAccess()` from a user action (first use), not at launch.
/// The gateway is thread-safe (see `SystemAccessibilityGateway`), so the mover may run off the main thread.
public final class WindowMover: @unchecked Sendable {
    private let gateway: AccessibilityGateway
    private let ownPID: Int32
    private let logFile: URL?

    /// - Parameter logFile: where the `window-scan` diagnostic event goes (one line per scan); nil disables it.
    public init(
        gateway: AccessibilityGateway, ownPID: Int32 = ProcessInfo.processInfo.processIdentifier, logFile: URL? = nil
    ) {
        self.gateway = gateway; self.ownPID = ownPID; self.logFile = logFile
    }

    public var isTrusted: Bool { gateway.isTrusted() }

    /// Triggers the system permission prompt. Only call from a user action.
    @discardableResult public func requestAccess() -> Bool { gateway.requestTrust() }

    /// How many windows `moveWindows` would move, without moving or prompting.
    /// nil when unknown: Accessibility not granted, or nothing found while some apps failed to answer.
    public func pendingCount(from source: DisplayRect?, to destination: DisplayRect) -> Int? {
        guard let source else { return 0 }
        guard gateway.isTrusted() else { return nil }
        let p = plan(from: source, to: destination, context: .notificationProbe)
        return p.unknown ? nil : p.moves.count
    }

    private struct Plan { var moves: [WindowMove]; var unknown: Bool }

    private func plan(from source: DisplayRect, to destination: DisplayRect, context: AXScanContext) -> Plan {
        let scan = gateway.scanWindows(context: context)
        // A minimized/full-screen flag that failed to read arrives as false, so such a window is NOT excluded.
        var excluded = ["minimized": 0, "full_screen": 0, "own_app": 0, "outside_source": 0]
        var candidates: [AXWindowSnapshot] = []
        for w in scan.windows {
            if w.pid == ownPID { excluded["own_app", default: 0] += 1 }
            else if w.isMinimized { excluded["minimized", default: 0] += 1 }
            else if w.isFullScreen { excluded["full_screen", default: 0] += 1 }
            else { candidates.append(w) }
        }
        let moves = WindowRelocation.plan(
            windows: candidates.map { WindowInfo(id: $0.id, frame: $0.frame) }, source: source, destination: destination)
        excluded["outside_source"] = candidates.count - moves.count
        let unknown = moves.isEmpty && scan.hadFailures
        if let logFile {
            let line = WindowScanLog.line(
                now: Date(), context: context, scan: scan, candidates: candidates.count, excluded: excluded,
                result: unknown ? "unknown" : (moves.isEmpty ? "empty" : "found"))
            do { try StartupLog.append(line: line, to: logFile) } catch {
                FileHandle.standardError.write(Data("falha ao gravar \(logFile.path): \(error)\n".utf8))
            }
        }
        return Plan(moves: moves, unknown: unknown)
    }

    /// - Parameters:
    ///   - source: bounds of the iPad display, or nil if it is not connected.
    ///   - destination: visible frame (menu bar/Dock excluded) of the main display.
    public func moveWindows(from source: DisplayRect?, to destination: DisplayRect) -> WindowMoveResult {
        guard let source else { return .sourceDisplayMissing }
        guard gateway.isTrusted() else { return .notTrusted }
        let p = plan(from: source, to: destination, context: .userAction)
        if p.unknown { return .unreadable }
        let done = p.moves.reduce(0) { $0 + (gateway.apply($1) ? 1 : 0) }
        if p.moves.isEmpty { return .nothingToMove }
        return done == 0 ? .failed(p.moves.count) : .moved(done)
    }
}

/// The `window-scan` diagnostic event (`app.jsonl`): one JSON line per scan. Counts and pids only, never window titles.
/// Keys: event, ts, context, duration_ms, apps_scanned, apps [{pid, windows}], windows, candidates,
/// excluded {minimized, full_screen, own_app, outside_source}, ax_errors {"<attr>:<code>": n}, budget_exceeded, result.
public enum WindowScanLog {
    public static func line(
        now: Date, context: AXScanContext, scan: AXWindowScan, candidates: Int, excluded: [String: Int], result: String
    ) -> Data {
        let object: [String: Any] = [
            "event": "window-scan", "ts": ISO8601DateFormatter().string(from: now), "context": context.logName,
            "duration_ms": scan.durationMs, "apps_scanned": scan.apps.count,
            "apps": scan.apps.map { ["pid": Int($0.pid), "windows": $0.windows] },
            "windows": scan.windows.count, "candidates": candidates, "excluded": excluded,
            "ax_errors": scan.errors, "budget_exceeded": scan.budgetExceeded, "result": result,
        ]
        var data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        data.append(0x0A)
        return data
    }
}

/// Real implementation over AXUIElement. Not exercised by tests (needs the permission and real apps).
/// Thread-safe: `elements` is guarded by a lock, so the disconnect-notice probe can run in the background while a
/// user action runs on the main thread. Every AX call has a short messaging timeout, so a hung app cannot block.
public final class SystemAccessibilityGateway: AccessibilityGateway, @unchecked Sendable {
    private let lock = NSLock()
    private var elements: [Int: AXUIElement] = [:]
    public init() {}

    public func isTrusted() -> Bool { AXIsProcessTrusted() }

    public func requestTrust() -> Bool {
        // Literal of kAXTrustedCheckOptionPrompt (the C global is not usable under Swift 6 concurrency checking).
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public func scanWindows(context: AXScanContext) -> AXWindowScan {
        let start = Date()
        var recorder = AXScanRecorder()
        var found: [Int: AXUIElement] = [:]
        var out: [AXWindowSnapshot] = []
        var nextID = 0
        var budgetExceeded = false
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if Date().timeIntervalSince(start) > context.totalBudget { budgetExceeded = true; break }
            let pid = app.processIdentifier
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appEl, context.elementTimeout)
            var raw: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &raw)
            guard err == .success, let wins = raw as? [AXUIElement] else {
                // .noValue/.attributeUnsupported mean "no windows"; anything else (timeout = cannotComplete) is a failure.
                if err != .noValue && err != .attributeUnsupported {
                    recorder.error(attribute: "AXWindows", code: err.rawValue)
                }
                recorder.app(pid: pid, windows: 0)
                continue
            }
            recorder.app(pid: pid, windows: wins.count)
            for w in wins {
                AXUIElementSetMessagingTimeout(w, context.elementTimeout)
                guard let p = point(w, kAXPositionAttribute, &recorder),
                      let s = size(w, kAXSizeAttribute, &recorder) else { continue }
                nextID += 1
                found[nextID] = w
                // A flag that fails to read counts as false (window not excluded) and the error is recorded.
                out.append(AXWindowSnapshot(
                    id: nextID, pid: pid,
                    frame: DisplayRect(x: p.x, y: p.y, width: s.width, height: s.height),
                    isMinimized: bool(w, kAXMinimizedAttribute, &recorder),
                    isFullScreen: bool(w, "AXFullScreen", &recorder)))
            }
        }
        lock.withLock { elements = found }
        return recorder.finish(
            windows: out, budgetExceeded: budgetExceeded, durationMs: Int(Date().timeIntervalSince(start) * 1000))
    }

    public func apply(_ move: WindowMove) -> Bool {
        guard let el = lock.withLock({ elements[move.id] }) else { return false }
        var size = CGSize(width: move.frame.width, height: move.frame.height)
        var pos = CGPoint(x: move.frame.x, y: move.frame.y)
        guard let sizeV = AXValueCreate(.cgSize, &size), let posV = AXValueCreate(.cgPoint, &pos) else { return false }
        // Size first so the window fits, then position (the OS may clamp position by current size), then size again.
        let a = AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sizeV)
        let b = AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, posV)
        _ = AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sizeV)
        return a == .success && b == .success
    }

    private func value(_ el: AXUIElement, _ attr: String, _ rec: inout AXScanRecorder) -> CFTypeRef? {
        var raw: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, attr as CFString, &raw)
        if err == .success { return raw }
        if err != .noValue && err != .attributeUnsupported { rec.error(attribute: attr, code: err.rawValue) }
        return nil
    }
    private func point(_ el: AXUIElement, _ attr: String, _ rec: inout AXScanRecorder) -> CGPoint? {
        guard let v = value(el, attr, &rec), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }
    private func size(_ el: AXUIElement, _ attr: String, _ rec: inout AXScanRecorder) -> CGSize? {
        guard let v = value(el, attr, &rec), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }
    private func bool(_ el: AXUIElement, _ attr: String, _ rec: inout AXScanRecorder) -> Bool {
        (value(el, attr, &rec) as? Bool) ?? false
    }
}
