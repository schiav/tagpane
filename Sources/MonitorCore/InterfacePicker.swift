import Foundation

/// Pure choice of the LAN interface/IPv4 to bind (plan §3.5). No I/O: callers feed it `getifaddrs` data and the
/// default-route interface name.
public enum InterfacePicker {
    /// Tunnel/virtual-link prefixes that never carry the LAN the iPad is on (VPN, AirDrop links, etc.).
    static let tunnelPrefixes = ["utun", "ipsec", "ppp", "gif", "stf", "awdl", "llw", "ap", "anpi"]

    static func isTunnel(_ name: String) -> Bool { tunnelPrefixes.contains { name.hasPrefix($0) } }

    /// Preference: default-route interface (if usable, private and not a tunnel) → physical `en*` → anything else
    /// (e.g. a `bridge*` from VMs/Internet sharing), in the received order. nil when nothing qualifies.
    public static func pick(interfaces: [NetworkInterface], defaultRouteInterface: String?) -> NetworkInterface? {
        let candidates = interfaces.filter {
            $0.isUsable && !isTunnel($0.name) && !MonitorConfig.isReservedRange($0.ipv4) && MonitorConfig.isRFC1918($0.ipv4)
        }
        if let route = defaultRouteInterface, let hit = candidates.first(where: { $0.name == route }) { return hit }
        return candidates.first { $0.name.hasPrefix("en") } ?? candidates.first
    }
}
