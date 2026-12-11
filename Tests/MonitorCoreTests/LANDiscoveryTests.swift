import Darwin
import Testing
@testable import MonitorCore

@Suite struct LANDiscoveryTests {
    static let up = UInt32(IFF_UP | IFF_RUNNING)
    static let loop = UInt32(IFF_UP | IFF_RUNNING | IFF_LOOPBACK)
    func nic(_ n: String, _ ip: String, _ f: UInt32 = up) -> NetworkInterface { .init(name: n, ipv4: ip, flags: f) }

    @Test func prefersTheDefaultRouteInterface() throws {
        let ifs = [nic("en0", "10.0.0.5"), nic("en1", "192.168.77.9")]
        #expect(try LANDiscovery.pickAddress(interfaces: ifs, defaultRouteInterface: "en1") == "192.168.77.9")
    }

    @Test func fallsBackToFirstActivePrivateInterfaceWhenRouteIsPublicOrMissing() throws {
        let ifs = [nic("lo0", "127.0.0.1", Self.loop), nic("en5", "198.51.100.4"), nic("en0", "10.0.0.5"), nic("en1", "192.168.77.9")]
        #expect(try LANDiscovery.pickAddress(interfaces: ifs, defaultRouteInterface: "en5") == "10.0.0.5")
        #expect(try LANDiscovery.pickAddress(interfaces: ifs, defaultRouteInterface: nil) == "10.0.0.5")
        #expect(try LANDiscovery.pickAddress(interfaces: ifs, defaultRouteInterface: "gone0") == "10.0.0.5")
    }

    @Test func skipsDownLoopbackLinkLocalAndNonPrivate() {
        let ifs = [
            nic("lo0", "127.0.0.1", Self.loop), nic("en0", "10.0.0.5", UInt32(IFF_UP)),   // sem RUNNING
            nic("en1", "10.0.0.6", 0), nic("en2", "169.254.3.3"), nic("en3", "192.0.2.8"),
        ]
        #expect(throws: LANDiscoveryError.noLocalNetwork) { try LANDiscovery.pickAddress(interfaces: ifs, defaultRouteInterface: "en0") }
        #expect(throws: LANDiscoveryError.noLocalNetwork) { try LANDiscovery.pickAddress(interfaces: [], defaultRouteInterface: nil) }
    }

    @Test func errorIsClear() {
        #expect(LANDiscoveryError.noLocalNetwork.description.contains("Sem rede local"))
    }

    @Test func parsesHostOverride() {
        #expect(LANDiscovery.hostOverride(arguments: ["app", "--host", "10.1.2.3"]) == "10.1.2.3")
        #expect(LANDiscovery.hostOverride(arguments: ["app", "--host=10.1.2.3"]) == "10.1.2.3")
        #expect(LANDiscovery.hostOverride(arguments: ["app", "--host"]) == nil)
        #expect(LANDiscovery.hostOverride(arguments: ["app"]) == nil)
    }

    @Test func parsesDefaultRouteOutput() {
        let out = "   route to: default\ndestination: default\n       mask: default\n    gateway: 10.0.0.1\n  interface: en1\n      flags: <UP,GATEWAY>\n"
        #expect(LANDiscovery.parseDefaultRoute(out) == "en1")
        #expect(LANDiscovery.parseDefaultRoute("route: writing to routing socket: not in table\n") == nil)
    }
}
