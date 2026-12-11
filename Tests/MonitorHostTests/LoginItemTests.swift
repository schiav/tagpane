import Testing
@testable import MonitorHost

private final class FakeService: LoginItemService, @unchecked Sendable {
    var state: LoginItemState
    var registerResult: LoginItemState?       // state after register(); nil keeps `state`
    var registerError: Error?
    var calls: [String] = []
    init(_ s: LoginItemState) { state = s }
    var status: LoginItemState { state }
    func register() throws {
        calls.append("register")
        if let registerError { throw registerError }
        if let registerResult { state = registerResult }
    }
    func unregister() throws { calls.append("unregister"); state = .notRegistered }
    func openLoginItemsSettings() { calls.append("openSettings") }
}

private struct Boom: Error {}

@Suite struct LoginItemTests {
    @Test func presentationFollowsState() {
        #expect(LoginItemPresentation.make(.notRegistered, strings: .ptBR) == .init(title: "Iniciar com o macOS", checked: false))
        #expect(LoginItemPresentation.make(.enabled, strings: .ptBR) == .init(title: "Iniciar com o macOS", checked: true))
        // Waiting for approval: not checked, and the title tells the user where to go.
        #expect(LoginItemPresentation.make(.requiresApproval, strings: .ptBR) == .init(title: "Aprovar em Itens de Início…", checked: false))
        #expect(LoginItemPresentation.make(.notFound, strings: .ptBR) == .init(title: "Iniciar com o macOS", checked: false))
    }

    @Test func toggleEnablesWhenOff() {
        let s = FakeService(.notRegistered); s.registerResult = .enabled
        let c = LoginItemController(service: s)
        #expect(c.toggle() == .enabled)
        #expect(s.calls == ["register"])
    }

    @Test func toggleDisablesWhenOn() {
        let s = FakeService(.enabled)
        let c = LoginItemController(service: s)
        #expect(c.toggle() == .disabled)
        #expect(s.calls == ["unregister"])
    }

    @Test func registerLeavingRequiresApprovalOpensSettings() {
        let s = FakeService(.notRegistered); s.registerResult = .requiresApproval
        let c = LoginItemController(service: s)
        #expect(c.toggle() == .needsApproval)
        #expect(s.calls == ["register", "openSettings"])
    }

    @Test func clickWhileAwaitingApprovalOnlyOpensSettings() {
        let s = FakeService(.requiresApproval)
        let c = LoginItemController(service: s)
        #expect(c.toggle() == .needsApproval)
        #expect(s.calls == ["openSettings"])
    }

    @Test func registerFailureIsReportedNotThrown() {
        let s = FakeService(.notRegistered); s.registerError = Boom()
        let c = LoginItemController(service: s)
        if case .failed(let message) = c.toggle() { #expect(!message.isEmpty) } else { Issue.record("expected .failed") }
        #expect(s.calls == ["register"])
    }

    @Test func enableIsIdempotent() {
        let s = FakeService(.enabled)
        let c = LoginItemController(service: s)
        #expect(c.enable() == .enabled)
        #expect(s.calls.isEmpty)
    }
}
