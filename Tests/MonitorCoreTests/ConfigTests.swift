import Testing
@testable import MonitorCore

@Suite struct ConfigTests {
    @Test func acceptsValidConfig() throws {
        let c = try MonitorConfig(host: "192.168.1.33", port: 8443,
                                  certPath: "/tmp/cert.pem", keyPath: "/tmp/key.pem")
        #expect(c.host == "192.168.1.33")
        #expect(c.port == 8443)
    }

    @Test(arguments: [0, -1, 65536, 100_000])
    func rejectsPortOutOfRange(port: Int) {
        #expect(throws: ConfigError.invalidPort(port)) {
            try MonitorConfig(host: "192.168.1.33", port: port, certPath: "/c", keyPath: "/k")
        }
    }

    @Test(arguments: ["", "localhost", "example.com", "::1", "10.0.0", "192.168.1.256",
                      "192.168.1.33.1", "01.2.3.4", " 1.2.3.4", "1.2.3.4 ", "a.b.c.d", "1.2.3.-4"])
    func rejectsNonIPv4Host(host: String) {
        #expect(throws: ConfigError.invalidHost(host)) {
            try MonitorConfig(host: host, port: 8443, certPath: "/c", keyPath: "/k")
        }
    }

    @Test func rejectsEmptyPaths() {
        #expect(throws: ConfigError.emptyPath("certPath")) {
            try MonitorConfig(host: "10.0.0.1", port: 8443, certPath: "", keyPath: "/k")
        }
        #expect(throws: ConfigError.emptyPath("keyPath")) {
            try MonitorConfig(host: "10.0.0.1", port: 8443, certPath: "/c", keyPath: "  ")
        }
    }

    // MARK: B7/N2 — o init é permissivo e documentado; a política de produção é validateForLANBind.

    /// O init só valida a sintaxe de unicast IPv4: estes endereços entram (loopback serve para testes).
    @Test(arguments: ["127.0.0.1", "127.255.255.254", "169.254.1.1", "0.1.2.3", "240.0.0.1", "254.1.1.1", "8.8.8.8"])
    func initStaysPermissiveForUnicastIPv4(host: String) throws {
        let c = try MonitorConfig(host: host, port: 8443, certPath: "/c", keyPath: "/k")
        #expect(c.host == host)
    }

    @Test(arguments: ["0.0.0.0", "255.255.255.255", "224.0.0.1", "239.255.255.255"])
    func initStillRejectsAnyBroadcastAndMulticast(host: String) {
        #expect(throws: ConfigError.invalidHost(host)) {
            try MonitorConfig(host: host, port: 8443, certPath: "/c", keyPath: "/k")
        }
    }

    func config(_ host: String) throws -> MonitorConfig {
        try MonitorConfig(host: host, port: 8443, certPath: "/c", keyPath: "/k")
    }

    @Test(arguments: ["0.0.0.1", "0.255.255.255", "127.0.0.1", "127.1.2.3", "169.254.0.1", "169.254.255.254",
                      "240.0.0.1", "250.1.1.1", "255.255.255.254"])
    func lanBindRejectsReservedRanges(host: String) throws {
        let c = try config(host)
        #expect(throws: LANBindError.reservedRange(host)) { try c.validateForLANBind(localAddresses: [host]) }
    }

    @Test(arguments: ["8.8.8.8", "1.1.1.1", "172.15.255.255", "172.32.0.1", "192.167.1.1", "192.169.1.1", "11.0.0.1", "100.64.0.1"])
    func lanBindRejectsPublicAndNonRFC1918(host: String) throws {
        let c = try config(host)
        #expect(throws: LANBindError.notPrivate(host)) { try c.validateForLANBind(localAddresses: [host]) }
    }

    @Test(arguments: ["10.0.0.1", "10.255.255.254", "172.16.0.1", "172.31.255.254", "192.168.0.1", "192.168.1.33"])
    func lanBindAcceptsRFC1918OnALocalInterface(host: String) throws {
        let c = try config(host)
        try c.validateForLANBind(localAddresses: ["127.0.0.1", host])
    }

    @Test func lanBindRejectsAnAddressThatIsNotOnAnyInterface() throws {
        let c = try config("192.168.1.33")
        #expect(throws: LANBindError.notOnLocalInterface("192.168.1.33")) {
            try c.validateForLANBind(localAddresses: ["127.0.0.1", "192.168.1.34", "10.0.0.2"])
        }
        #expect(throws: LANBindError.notOnLocalInterface("192.168.1.33")) { try c.validateForLANBind(localAddresses: []) }
    }

    @Test func lanBindMessagesAreReadable() {
        for e: LANBindError in [.reservedRange("127.0.0.1"), .notPrivate("8.8.8.8"), .notOnLocalInterface("10.0.0.9")] {
            #expect(e.message(.ptBR).contains(e.address))
            #expect(e.message(.en).contains(e.address))
        }
    }

    @Test func rangeHelpersAtTheBoundaries() {
        #expect(MonitorConfig.isReservedRange("0.0.0.1") && MonitorConfig.isReservedRange("127.0.0.1"))
        #expect(MonitorConfig.isReservedRange("169.254.0.0") && !MonitorConfig.isReservedRange("169.253.255.255"))
        #expect(MonitorConfig.isReservedRange("240.0.0.0") && !MonitorConfig.isReservedRange("239.255.255.255"))
        #expect(!MonitorConfig.isReservedRange("192.168.1.1"))
        #expect(MonitorConfig.isRFC1918("172.16.0.0") && MonitorConfig.isRFC1918("172.31.255.255"))
        #expect(!MonitorConfig.isRFC1918("172.15.255.255") && !MonitorConfig.isRFC1918("172.32.0.0"))
    }

    @Test func realInterfaceListIncludesLoopback() {
        let addrs = LocalInterfaces.ipv4Addresses()
        #expect(addrs.contains("127.0.0.1"))
        #expect(addrs.allSatisfy { MonitorConfig.isIPv4Literal($0) })
    }

    @Test func realLoopbackFailsTheLANPolicyButPassesInit() throws {
        let c = try config("127.0.0.1")
        #expect(throws: LANBindError.reservedRange("127.0.0.1")) { try c.validateForLANBind() }
    }
}
