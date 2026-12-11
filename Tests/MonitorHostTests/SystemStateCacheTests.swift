import Testing
@testable import MonitorHost

private final class FakeGateway: SystemStateGateway {
    var login: LoginItemState = .notRegistered
    var permission: ScreenPermission = .denied
    var loginQueries = 0
    var permissionQueries = 0
    func loginState() -> LoginItemState { loginQueries += 1; return login }
    func screenPermission() -> ScreenPermission { permissionQueries += 1; return permission }
}

@Suite("SystemStateCache: no polling")
struct SystemStateCacheTests {
    @Test func firstSnapshotQueriesOnce() {
        let g = FakeGateway()
        let cache = SystemStateCache(gateway: g)
        _ = cache.snapshot()
        #expect(g.loginQueries == 1 && g.permissionQueries == 1)
    }

    @Test func manyTicksAddNoQueries() {
        let g = FakeGateway()
        let cache = SystemStateCache(gateway: g)
        _ = cache.snapshot()
        for _ in 0..<400 { _ = cache.snapshot() }   // 100 s of 0.25 s ticks
        #expect(g.loginQueries == 1 && g.permissionQueries == 1)
    }

    @Test func openingTheMenuQueriesExactlyOnce() {
        let g = FakeGateway()
        let cache = SystemStateCache(gateway: g)
        _ = cache.snapshot()
        cache.invalidate()                          // menuWillOpen
        for _ in 0..<10 { _ = cache.snapshot() }
        #expect(g.loginQueries == 2 && g.permissionQueries == 2)
    }

    @Test func invalidatingTwiceBeforeReadingStillQueriesOnce() {
        let g = FakeGateway()
        let cache = SystemStateCache(gateway: g)
        _ = cache.snapshot()
        cache.invalidate(); cache.invalidate()
        _ = cache.snapshot()
        #expect(g.loginQueries == 2)
    }

    @Test func freshValueAfterInvalidate() {
        let g = FakeGateway()
        let cache = SystemStateCache(gateway: g)
        #expect(cache.snapshot() == .init(login: .notRegistered, permission: .denied))
        g.login = .enabled; g.permission = .granted
        #expect(cache.snapshot().login == .notRegistered)   // stale until invalidated
        cache.invalidate()
        #expect(cache.snapshot() == .init(login: .enabled, permission: .granted))
    }
}
