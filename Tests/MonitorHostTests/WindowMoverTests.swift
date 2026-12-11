import Foundation
import Testing
import MonitorCore
@testable import MonitorHost

final class FakeAccessibility: AccessibilityGateway, @unchecked Sendable {
    var trusted = true
    var windows: [AXWindowSnapshot] = []
    var errors: [String: Int] = [:]
    var budgetExceeded = false
    private(set) var contexts: [AXScanContext] = []
    private(set) var requestCount = 0
    private(set) var listCount = 0
    private(set) var applied: [WindowMove] = []
    var failIDs: Set<Int> = []
    func isTrusted() -> Bool { trusted }
    func requestTrust() -> Bool { requestCount += 1; return trusted }
    func scanWindows(context: AXScanContext) -> AXWindowScan {
        listCount += 1; contexts.append(context)
        return AXWindowScan(windows: windows, errors: errors, budgetExceeded: budgetExceeded)
    }
    func apply(_ move: WindowMove) -> Bool { applied.append(move); return !failIDs.contains(move.id) }
}

@Suite struct WindowMoverTests {
    let source = DisplayRect(x: 1440, y: 0, width: 1024, height: 768)
    let dest = DisplayRect(x: 0, y: 25, width: 1440, height: 800)
    func win(_ id: Int, x: Double = 1500, pid: Int32 = 100, min: Bool = false, fs: Bool = false) -> AXWindowSnapshot {
        AXWindowSnapshot(id: id, pid: pid, frame: DisplayRect(x: x, y: 50, width: 300, height: 200), isMinimized: min, isFullScreen: fs)
    }

    @Test func movesWindowsOnSource() {
        let g = FakeAccessibility(); g.windows = [win(1), win(2, x: 100)]
        let r = WindowMover(gateway: g, ownPID: 1).moveWindows(from: source, to: dest)
        #expect(r == .moved(1))
        #expect(g.applied.map(\.id) == [1])
    }

    @Test func notTrustedDoesNothingAndNeverPrompts() {
        let g = FakeAccessibility(); g.trusted = false; g.windows = [win(1)]
        let r = WindowMover(gateway: g, ownPID: 1).moveWindows(from: source, to: dest)
        #expect(r == .notTrusted)
        #expect(g.requestCount == 0 && g.listCount == 0 && g.applied.isEmpty)
    }

    @Test func sourceMissingReturnsTyped() {
        let g = FakeAccessibility(); g.windows = [win(1)]
        let r = WindowMover(gateway: g, ownPID: 1).moveWindows(from: nil, to: dest)
        #expect(r == .sourceDisplayMissing)
        #expect(g.applied.isEmpty)
    }

    @Test func nothingToMoveWhenListEmptyOrAllElsewhere() {
        let g = FakeAccessibility()
        let m = WindowMover(gateway: g, ownPID: 1)
        #expect(m.moveWindows(from: source, to: dest) == .nothingToMove)
        g.windows = [win(1, x: 10)]
        #expect(m.moveWindows(from: source, to: dest) == .nothingToMove)
    }

    @Test func ignoresMinimizedFullScreenAndOwnWindows() {
        let g = FakeAccessibility()
        g.windows = [win(1, min: true), win(2, fs: true), win(3, pid: 77), win(4)]
        let r = WindowMover(gateway: g, ownPID: 77).moveWindows(from: source, to: dest)
        #expect(r == .moved(1))
        #expect(g.applied.map(\.id) == [4])
    }

    @Test func countsOnlyMovesTheGatewayApplied() {
        let g = FakeAccessibility(); g.windows = [win(1), win(2)]; g.failIDs = [1]
        #expect(WindowMover(gateway: g, ownPID: 1).moveWindows(from: source, to: dest) == .moved(1))
        g.failIDs = [1, 2]
        #expect(WindowMover(gateway: g, ownPID: 1).moveWindows(from: source, to: dest) == .failed(2))   // R-M6 M1
    }

    @Test func requestAccessPromptsOnlyWhenCalledExplicitly() {
        let g = FakeAccessibility(); g.trusted = false
        let m = WindowMover(gateway: g, ownPID: 1)
        _ = m.moveWindows(from: source, to: dest)
        #expect(g.requestCount == 0)
        #expect(m.requestAccess() == false)
        #expect(g.requestCount == 1)
    }

    @Test func pendingCountNeedsTrustAndNeverMoves() {
        let g = FakeAccessibility(); g.windows = [win(1), win(2, x: 100), win(3, min: true)]
        let m = WindowMover(gateway: g, ownPID: 1)
        #expect(m.pendingCount(from: source, to: dest) == 1)
        #expect(g.applied.isEmpty)
        #expect(m.pendingCount(from: nil, to: dest) == 0)
        g.trusted = false
        #expect(m.pendingCount(from: source, to: dest) == nil)
        #expect(g.requestCount == 0)
    }

    @Test func resultMessagesAreInPortuguese() {
        #expect(WindowMoveMessage.make(.moved(1), strings: .ptBR).message.hasPrefix("1 janela foi trazida para a tela principal."))
        #expect(WindowMoveMessage.make(.moved(3), strings: .ptBR).message.hasPrefix("3 janelas foram trazidas para a tela principal."))
        #expect(WindowMoveMessage.make(.nothingToMove, strings: .ptBR).message.hasPrefix("Não há janelas na tela do iPad."))
        #expect(WindowMoveMessage.make(.failed(2), strings: .ptBR).message.hasPrefix("Não consegui mover 2 janelas."))
        #expect(WindowMoveMessage.make(.failed(1), strings: .ptBR).message.hasPrefix("Não consegui mover 1 janela."))
        // R-M6 M2: every result alert says that other Spaces are not covered.
        for r in [WindowMoveResult.moved(2), .nothingToMove, .failed(1)] {
            #expect(WindowMoveMessage.make(r, strings: .ptBR).message.hasSuffix("Janelas em outros Espaços não são movidas."))
        }
        #expect(WindowMoveMessage.make(.sourceDisplayMissing, strings: .ptBR).title == "Monitor 1024 × 768 não encontrado")
        let denied = WindowMoveMessage.make(.notTrusted, strings: .ptBR)
        #expect(denied.message.contains("Privacidade e Segurança"))
        #expect(denied.message.contains("Acessibilidade"))
    }

    // MARK: F-GP4

    @Test func contextTimeoutsAndBudgetsAreNamedConstants() {
        #expect(AXScanContext.userAction.elementTimeout == 2.0)
        #expect(AXScanContext.userAction.totalBudget == 5.0)
        #expect(AXScanContext.notificationProbe.elementTimeout == 1.0)
        #expect(AXScanContext.notificationProbe.totalBudget == 3.0)
        #expect(AXScanContext.userAction.logName == "user_action")
        #expect(AXScanContext.notificationProbe.logName == "notification_probe")
    }

    @Test func chromeTimeoutWithNothingElseIsUnreadableNotEmpty() {
        let g = FakeAccessibility(); g.errors = ["AXWindows:-25204": 1]   // Chrome: kAXErrorCannotComplete (timeout)
        let m = WindowMover(gateway: g, ownPID: 1)
        #expect(m.moveWindows(from: source, to: dest) == .unreadable)
        #expect(m.pendingCount(from: source, to: dest) == nil)
    }

    @Test func budgetExceededWithNothingFoundIsUnreadable() {
        let g = FakeAccessibility(); g.budgetExceeded = true
        #expect(WindowMover(gateway: g, ownPID: 1).moveWindows(from: source, to: dest) == .unreadable)
    }

    @Test func partialFailureStillMovesWhatWasFound() {
        let g = FakeAccessibility(); g.windows = [win(1)]; g.errors = ["AXWindows:-25204": 1]
        let m = WindowMover(gateway: g, ownPID: 1)
        #expect(m.moveWindows(from: source, to: dest) == .moved(1))
        #expect(m.pendingCount(from: source, to: dest) == 1)
    }

    @Test func cleanEmptyScanStaysNothingToMove() {
        let g = FakeAccessibility()
        #expect(WindowMover(gateway: g, ownPID: 1).moveWindows(from: source, to: dest) == .nothingToMove)
        #expect(WindowMover(gateway: g, ownPID: 1).pendingCount(from: source, to: dest) == 0)
    }

    @Test func userActionAndProbeUseTheirOwnContext() {
        let g = FakeAccessibility()
        let m = WindowMover(gateway: g, ownPID: 1)
        _ = m.moveWindows(from: source, to: dest)
        _ = m.pendingCount(from: source, to: dest)
        #expect(g.contexts == [.userAction, .notificationProbe])
    }

    @Test func unreadableMessageIsInPortuguese() {
        let t = WindowMoveMessage.make(.unreadable, strings: .ptBR)
        #expect(t.message == "Não consegui ler as janelas de alguns apps. Tente de novo.")
        #expect(!t.title.isEmpty)
    }

    @Test func recorderAggregatesErrorsByAttributeAndCode() {
        var r = AXScanRecorder()
        r.error(attribute: "AXWindows", code: -25204)
        r.error(attribute: "AXWindows", code: -25204)
        r.error(attribute: "AXPosition", code: -25202)
        r.app(pid: 10, windows: 2)
        r.app(pid: 11, windows: 0)
        let scan = r.finish(windows: [], budgetExceeded: false, durationMs: 42)
        #expect(scan.errors == ["AXWindows:-25204": 2, "AXPosition:-25202": 1])
        #expect(scan.apps == [AXAppScan(pid: 10, windows: 2), AXAppScan(pid: 11, windows: 0)])
        #expect(scan.durationMs == 42)
        #expect(scan.hadFailures)
    }

    @Test func logLineHasCountsAndPidsButNoTitles() throws {
        let g = FakeAccessibility()
        g.windows = [win(1, pid: 50), win(2, x: 10, pid: 50), win(3, min: true), win(4, fs: true), win(5, pid: 77)]
        g.errors = ["AXWindows:-25204": 1]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("F-GP4-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let m = WindowMover(gateway: g, ownPID: 77, logFile: file)
        _ = m.moveWindows(from: source, to: dest)
        let line = try String(contentsOf: file, encoding: .utf8)
        let obj = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(obj["event"] as? String == "window-scan")
        #expect(obj["context"] as? String == "user_action")
        #expect(obj["windows"] as? Int == 5)
        #expect(obj["candidates"] as? Int == 2)
        #expect(obj["result"] as? String == "found")
        #expect(obj["ax_errors"] as? [String: Int] == ["AXWindows:-25204": 1])
        let ex = try #require(obj["excluded"] as? [String: Int])
        #expect(ex == ["minimized": 1, "full_screen": 1, "own_app": 1, "outside_source": 1])
        #expect(obj["duration_ms"] is Int && obj["ts"] is String)
        #expect(!line.contains("title"))
    }

    @Test func logResultIsUnknownWhenNothingFoundAndErrors() throws {
        let g = FakeAccessibility(); g.errors = ["AXWindows:-25204": 1]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("F-GP4-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = WindowMover(gateway: g, ownPID: 1, logFile: file).pendingCount(from: source, to: dest)
        let obj = try #require(JSONSerialization.jsonObject(with: Data(try Data(contentsOf: file))) as? [String: Any])
        #expect(obj["result"] as? String == "unknown")
        #expect(obj["context"] as? String == "notification_probe")
    }
}
