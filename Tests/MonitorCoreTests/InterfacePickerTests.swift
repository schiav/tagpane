import Darwin
import Testing
@testable import MonitorCore

@Suite struct InterfacePickerTests {
    static let up = UInt32(IFF_UP | IFF_RUNNING)
    func nic(_ n: String, _ ip: String, _ f: UInt32 = up) -> NetworkInterface { .init(name: n, ipv4: ip, flags: f) }
    func pick(_ ifs: [NetworkInterface], route: String?) -> String? {
        InterfacePicker.pick(interfaces: ifs, defaultRouteInterface: route)?.ipv4
    }

    @Test func wifiOnly() {
        #expect(pick([nic("lo0", "127.0.0.1", UInt32(IFF_UP | IFF_RUNNING | IFF_LOOPBACK)), nic("en1", "192.168.1.20")], route: "en1") == "192.168.1.20")
    }

    @Test func cableAndWifiFollowsDefaultRoute() {
        let ifs = [nic("en0", "10.1.0.5"), nic("en1", "192.168.1.20")]
        #expect(pick(ifs, route: "en0") == "10.1.0.5")
        #expect(pick(ifs, route: "en1") == "192.168.1.20")
    }

    @Test func vpnTunnelAsDefaultRouteIsIgnored() {
        let ifs = [nic("utun3", "10.8.0.2"), nic("en1", "192.168.1.20")]
        #expect(pick(ifs, route: "utun3") == "192.168.1.20")
        #expect(pick([nic("utun3", "10.8.0.2")], route: "utun3") == nil)
    }

    @Test func bridgeIsLastResortUnlessItIsTheRoute() {
        let ifs = [nic("bridge100", "192.168.64.1"), nic("en1", "192.168.1.20")]
        #expect(pick(ifs, route: nil) == "192.168.1.20")
        #expect(pick(ifs, route: "bridge100") == "192.168.64.1")
        #expect(pick([nic("bridge100", "192.168.64.1")], route: nil) == "192.168.64.1")
    }

    @Test func noneUsable() {
        #expect(pick([], route: nil) == nil)
        #expect(pick([nic("en1", "169.254.1.1"), nic("en0", "192.168.1.2", 0)], route: "en1") == nil)
    }

    @Test func lanDiscoveryUsesThePicker() throws {
        let ifs = [nic("utun3", "10.8.0.2"), nic("en1", "192.168.1.20")]
        #expect(try LANDiscovery.pickAddress(interfaces: ifs, defaultRouteInterface: "utun3") == "192.168.1.20")
        #expect(throws: LANDiscoveryError.noLocalNetwork) { try LANDiscovery.pickAddress(interfaces: [nic("utun3", "10.8.0.2")], defaultRouteInterface: "utun3") }
    }
}
