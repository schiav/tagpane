import Testing
@testable import MonitorNet

@Suite struct ServerIdentityTests {
    let id = ServerIdentity(publicHost: "192.0.2.10", port: 8443, hostNames: ["example-mac.local"])

    @Test func sanitizesNames() {
        #expect(ServerIdentity.sanitizedMDNSName("Example-Mac") == "Example-Mac.local")
        #expect(ServerIdentity.sanitizedMDNSName("Example-Mac.LOCAL") == "Example-Mac.local")
        for bad in ["", ".local", "a b", "a_b", "a.b", "a.b.local", "-a", "a-", "é", "a\u{0}b", "a/b", "a:8443", String(repeating: "a", count: 64)] {
            #expect(ServerIdentity.sanitizedMDNSName(bad) == nil, "\(bad)")
        }
    }

    @Test func invalidNamesAreDropped() {
        let i = ServerIdentity(publicHost: "192.0.2.10", port: 8443, hostNames: ["bad name.local", "ok.local", "OK.local"])
        #expect(i.hostNames == ["ok.local"])
        #expect(i.hostHeaders == ["192.0.2.10:8443", "ok.local:8443"])
    }

    @Test func hostAcceptsBothAuthoritiesCaseInsensitive() {
        for h in ["192.0.2.10:8443", "example-mac.local:8443", "Example-MAC.local:8443"] { #expect(id.isAllowedHost(h), "\(h)") }
    }

    @Test func lowercasingIsASCIIOnly() {
        let i = ServerIdentity(publicHost: "192.0.2.10", port: 8443, hostNames: ["kmac.local"])
        #expect(!i.isAllowedHost("\u{212A}mac.local:8443"))   // KELVIN SIGN
        #expect(!i.isAllowedOrigin("https://\u{212A}mac.local:8443"))
        #expect(i.isAllowedHost("KMAC.local:8443"))
    }

    @Test func hostRejectsOthers() {
        for h in ["other.local:8443", "example-mac.local.:8443", "example-mac.local", "example-mac.local:8444",
                  "exam ple.local:8443", "example-mac.local:8443 ", "192.0.2.11:8443", ""] {
            #expect(!id.isAllowedHost(h), "\(h)")
        }
        #expect(!id.isAllowedHost(nil))
    }

    @Test func originRules() {
        #expect(id.isAllowedOrigin("https://example-mac.local:8443"))
        #expect(id.isAllowedOrigin("https://192.0.2.10:8443"))
        for o in ["http://example-mac.local:8443", "https://example-mac.local:8444", "https://example-mac.local",
                  "https://example-mac.local.:8443", "https://other.local:8443", "example-mac.local:8443", "null", ""] {
            #expect(!id.isAllowedOrigin(o), "\(o)")
        }
        #expect(!id.isAllowedOrigin(nil))
    }

    @Test func cspListsEveryAuthority() {
        #expect(id.contentSecurityPolicy.contains("connect-src 'self' wss://192.0.2.10:8443 wss://example-mac.local:8443;"))
    }

    @Test func httpRoutesAnd403() {
        let routes = testRoutes()
        func status(_ host: String?) -> Int { routes.respond(method: .GET, uri: "/", host: host, identity: id).status }
        #expect(status("example-mac.local:8443") == 200)
        #expect(status("192.0.2.10:8443") == 200)
        #expect(status("other.local:8443") == 403)
        #expect(status("example-mac.local.:8443") == 403)
    }

    @Test func upgradeUsesTheList() {
        func v(_ o: String?, _ h: String?) -> UpgradeVerdict { UpgradeCheck.verify(path: "/signal", origin: o, host: h, identity: id) }
        #expect(v("https://example-mac.local:8443", "example-mac.local:8443") == .allowed)
        #expect(v("https://192.0.2.10:8443", "192.0.2.10:8443") == .allowed)
        #expect(v("https://other.local:8443", "example-mac.local:8443") == .forbidden(.origin))
        #expect(v("https://example-mac.local:8443", "other.local:8443") == .forbidden(.host))
        #expect(v("http://example-mac.local:8443", "example-mac.local:8443") == .forbidden(.origin))
    }

    @Test func systemNameIsSafeWhenPresent() {
        if let n = ServerIdentity.systemMDNSName() { #expect(ServerIdentity.sanitizedMDNSName(n) == n) }
    }
}

extension ServerIdentityTests {
    @Test func originSchemeIsExactButHostIsCaseInsensitive() {
        #expect(id.isAllowedOrigin("https://Example-MAC.local:8443"))
        #expect(!id.isAllowedOrigin("HTTPS://example-mac.local:8443"))
    }
}
