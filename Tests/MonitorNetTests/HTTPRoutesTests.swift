import Foundation
import Testing
@testable import MonitorNet

@Suite struct HTTPRoutesTests {
    let expectedCSP = [
        "default-src 'none'", "script-src 'self'", "style-src 'self'",
        "connect-src 'self' wss://192.168.1.33:8443", "media-src 'self' blob:", "img-src 'self'",
        "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
    ].joined(separator: "; ")

    func roundTrip(_ raw: String) throws -> ParsedResponse {
        let h = try Harness()
        try h.send(raw)
        return try #require(ParsedResponse(try h.outboundText()))
    }

    @Test func rootServes200WithHeadersAndCSP() throws {
        let r = try roundTrip(request("GET", "/"))
        #expect(r.status == 200)
        #expect(r.headers["content-type"] == "text/html; charset=utf-8")
        #expect(r.headers["cache-control"] == "no-store")
        #expect(r.headers["x-content-type-options"] == "nosniff")
        #expect(r.headers["referrer-policy"] == "no-referrer")
        #expect(r.headers["content-security-policy"] == expectedCSP)
        #expect(r.body == "<html>ok</html>")
    }

    @Test func cspIsBuiltFromIdentity() {
        #expect(testIdentity.contentSecurityPolicy == expectedCSP)
        #expect(testIdentity.hostHeader == "192.168.1.33:8443")
        #expect(testIdentity.origin == "https://192.168.1.33:8443")
    }

    @Test(arguments: [("/js/main.js", "application/javascript; charset=utf-8"), ("/css/style.css", "text/css; charset=utf-8"), ("/css/tokens.css", "text/css; charset=utf-8"), ("/js/connection.js", "application/javascript; charset=utf-8"), ("/js/storage.js", "application/javascript; charset=utf-8"), ("/icons/apple-touch-icon-152.png", "image/png")])
    func otherAssets(path: String, type: String) throws {
        let r = try roundTrip(request("GET", path))
        #expect(r.status == 200)
        #expect(r.headers["content-type"] == type)
    }

    @Test func healthz() throws {
        let r = try roundTrip(request("GET", "/healthz"))
        #expect(r.status == 200)
        #expect(r.headers["content-type"] == "application/json; charset=utf-8")
        #expect(r.body == #"{"ok":true,"protocolVersion":1}"#)
    }

    @Test func queryStringIsIgnored() throws {
        #expect(try roundTrip(request("GET", "/?x=1")).status == 200)
    }

    @Test(arguments: ["/nope", "/index.html", "/receiver.js", "/style.css", "/connection.js", "/storage.js", "/js/", "/js/../index.html", "/js/%2e%2e/index.html", "/js/main.js/", "/icons/x.png", "/js/main.JS", "/receiver.js/", "//", "/%2e", "/%2F", "/../etc/passwd", "/signal", "/healthz/", "/RECEIVER.JS"])
    func closedRouteTable404(path: String) throws {
        let r = try roundTrip(request("GET", path))
        #expect(r.status == 404)
        #expect(r.headers["content-security-policy"] == expectedCSP)
        #expect(r.body == "not found")
    }

    @Test(arguments: ["POST", "PUT", "DELETE", "PATCH", "OPTIONS"])
    func nonGetOnKnownRoute405(method: String) throws {
        let r = try roundTrip(request(method, "/"))
        #expect(r.status == 405)
        #expect(r.headers["allow"] == "GET")
        #expect(r.headers["content-security-policy"] == expectedCSP)
    }

    @Test func headOnKnownRoute405() throws {
        let r = try roundTrip(request("HEAD", "/"))
        #expect(r.status == 405)
    }

    @Test func nonGetOnUnknownRouteIs404() throws {
        #expect(try roundTrip(request("POST", "/nope")).status == 404)
    }

    @Test(arguments: [nil, "evil.example:8443", "192.168.1.33", "192.168.1.33:9999", "192.168.1.33:8443.evil"] as [String?])
    func hostMustMatchExactly(host: String?) throws {
        #expect(try roundTrip(request("GET", "/", host: host)).status == 403)
    }

    @Test func routeTableIsPureFunction() {
        let t = testRoutes()
        #expect(t.respond(method: .GET, uri: "/", host: testHostHeader, identity: testIdentity).status == 200)
        #expect(t.respond(method: .POST, uri: "/", host: testHostHeader, identity: testIdentity).status == 405)
        #expect(t.respond(method: .GET, uri: "/x", host: testHostHeader, identity: testIdentity).status == 404)
        #expect(t.respond(method: .GET, uri: "/", host: "x", identity: testIdentity).status == 403)
    }

    @Test func keepAliveServesTwoRequests() throws {
        let h = try Harness()
        try h.send(request("GET", "/") + request("GET", "/css/style.css"))
        let text = try h.outboundText()
        #expect(text.components(separatedBy: "HTTP/1.1 200").count == 3)
    }
}
