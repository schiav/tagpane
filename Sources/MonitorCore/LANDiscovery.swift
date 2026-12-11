import Darwin
import Foundation

/// Uma interface com IPv4 (nome, endereço e `ifa_flags`), como `getifaddrs` entrega.
public struct NetworkInterface: Equatable, Sendable {
    public let name: String
    public let ipv4: String
    public let flags: UInt32

    public init(name: String, ipv4: String, flags: UInt32) {
        self.name = name
        self.ipv4 = ipv4
        self.flags = flags
    }

    var isUsable: Bool {
        flags & UInt32(IFF_UP) != 0 && flags & UInt32(IFF_RUNNING) != 0 && flags & UInt32(IFF_LOOPBACK) == 0
    }
}

public enum LANDiscoveryError: Error, Equatable, Sendable, CustomStringConvertible {
    case noLocalNetwork

    public var description: String { "Sem rede local: nenhuma interface ativa com IPv4 privado (RFC 1918)." }
}

/// Descobre o IPv4 da LAN em tempo de execução (P17). A escolha é pura; `getifaddrs` e a rota padrão
/// ficam em `currentInterfaces()` / `defaultRouteInterfaceName()`.
public enum LANDiscovery {
    /// Delega a escolha a `InterfacePicker` (rota padrão → `en*` → resto; túneis ignorados).
    public static func pickAddress(interfaces: [NetworkInterface], defaultRouteInterface: String?) throws -> String {
        guard let hit = InterfacePicker.pick(interfaces: interfaces, defaultRouteInterface: defaultRouteInterface) else { throw LANDiscoveryError.noLocalNetwork }
        return hit.ipv4
    }

    /// `--host <IPv4>` / `--host=<IPv4>`; nil se ausente ou sem valor.
    public static func hostOverride(arguments: [String]) -> String? {
        for (i, arg) in arguments.enumerated() {
            if arg == "--host", i + 1 < arguments.count { return arguments[i + 1] }
            if arg.hasPrefix("--host="), arg.count > "--host=".count { return String(arg.dropFirst("--host=".count)) }
        }
        return nil
    }

    /// Saída de `route -n get default`: a linha `interface: en1`.
    public static func parseDefaultRoute(_ output: String) -> String? {
        for line in output.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("interface:") {
                let name = t.dropFirst("interface:".count).trimmingCharacters(in: .whitespaces)
                return name.isEmpty ? nil : name
            }
        }
        return nil
    }

    public static func currentInterfaces() -> [NetworkInterface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var result: [NetworkInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            guard let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            result.append(NetworkInterface(name: String(cString: ifa.pointee.ifa_name), ipv4: text, flags: ifa.pointee.ifa_flags))
        }
        return result
    }

    /// Nome da interface da rota padrão (`/sbin/route -n get default`); nil sem rota padrão.
    public static func defaultRouteInterfaceName() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/sbin/route")
        p.arguments = ["-n", "get", "default"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseDefaultRoute(String(decoding: data, as: UTF8.self))
    }

    public static func discover() throws -> String {
        try pickAddress(interfaces: currentInterfaces(), defaultRouteInterface: defaultRouteInterfaceName())
    }
}
