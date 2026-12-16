import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

private struct ClientIPController: Controller {
    func show(_ req: Request) async throws -> String {
        req.clientIP ?? "none"
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file.
private enum ClientIPRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("ip", ClientIPController.show)
    }
}

/// The resolver alone: `peer` is the socket's address, `forwardedFor` every
/// `X-Forwarded-For` line.
private func resolve(_ peer: String?, _ forwardedFor: [String], trusting list: String) throws -> String? {
    TrustedProxies.clientIP(peer: peer, forwardedFor: forwardedFor, trusted: try TrustedProxies(list))
}

@Suite("TrustedProxies and req.clientIP (ADR 0070 decision 6)")
struct ClientIPTests {
    @Test("with no trusted proxy, the peer is the client and X-Forwarded-For is ignored")
    func clientIPIgnoresForwardedForByDefault() throws {
        #expect(try resolve("203.0.113.7", ["198.51.100.1"], trusting: "") == "203.0.113.7")
        #expect(try resolve("10.0.0.5", ["198.51.100.1"], trusting: "") == "10.0.0.5")
        #expect(try resolve("::1", ["198.51.100.1"], trusting: " , ") == "::1")
    }

    @Test("X-Forwarded-For is read only when the peer is a configured proxy")
    func clientIPTrustsOnlyConfiguredProxies() throws {
        #expect(try resolve("10.0.0.5", ["198.51.100.1"], trusting: "10.0.0.5") == "198.51.100.1")
        #expect(try resolve("10.0.0.6", ["198.51.100.1"], trusting: "10.0.0.5") == "10.0.0.6")
        #expect(try resolve("172.20.1.9", ["198.51.100.1"], trusting: "172.16.0.0/12") == "198.51.100.1")
        #expect(try resolve("172.32.0.1", ["198.51.100.1"], trusting: "172.16.0.0/12") == "172.32.0.1")
        #expect(try resolve("2001:db8::7", ["198.51.100.1"], trusting: "2001:db8::/32") == "198.51.100.1")
        #expect(try resolve("2001:db9::7", ["198.51.100.1"], trusting: "2001:db8::/32") == "2001:db9::7")
        // A trusted proxy with no header: the proxy is all there is.
        #expect(try resolve("10.0.0.5", [], trusting: "10.0.0.5") == "10.0.0.5")
    }

    @Test("the rightmost untrusted hop wins, across lines; the leftmost when all are trusted")
    func rightmostUntrustedHopWins() throws {
        let trusted = "172.16.0.0/12, 10.0.0.5"
        #expect(
            try resolve("10.0.0.5", ["6.6.6.6, 198.51.100.1", "172.18.0.3"], trusting: trusted)
                == "198.51.100.1")
        #expect(try resolve("10.0.0.5", [" 172.18.0.4 ,172.18.0.3 "], trusting: trusted) == "172.18.0.4")
    }

    @Test("an unparsable entry stops the walk and the last good hop wins")
    func unparsableEntryStopsTheWalk() throws {
        let trusted = "172.16.0.0/12, 10.0.0.5"
        #expect(
            try resolve("10.0.0.5", ["198.51.100.1, garbage, 172.18.0.3"], trusting: trusted) == "172.18.0.3")
        #expect(try resolve("10.0.0.5", ["198.51.100.1:443"], trusting: trusted) == "10.0.0.5")
    }

    @Test("IPv4-mapped IPv6 is normalised before matching")
    func ipv4MappedIPv6Normalised() throws {
        #expect(try resolve("::ffff:10.0.0.5", ["198.51.100.1"], trusting: "10.0.0.5") == "198.51.100.1")
        #expect(
            try resolve("10.0.0.5", ["::ffff:172.18.0.3"], trusting: "10.0.0.5, 172.16.0.0/12")
                == "::ffff:172.18.0.3")
        #expect(try resolve("10.0.0.5", ["198.51.100.1"], trusting: "::ffff:10.0.0.0/104") == "198.51.100.1")
    }

    @Test("no peer address is no client IP")
    func noPeerIsNil() throws {
        #expect(try resolve(nil, ["198.51.100.1"], trusting: "10.0.0.5") == nil)
    }

    @Test(
        "a bad list throws, naming the entry",
        arguments: [
            ("10.0.0.0/33", "10.0.0.0/33"), ("nope", "nope"), ("10.0.0.5, 10.0.0.1/", "10.0.0.1/"),
            ("::1/129", "::1/129"), ("10.0.0.0/-1", "10.0.0.0/-1"), ("10.0.0.256", "10.0.0.256"),
        ] as [(String, String)])
    func badListThrows(list: String, entry: String) {
        #expect(throws: TrustedProxiesError.invalid(entry: entry)) { try TrustedProxies(list) }
        #expect(TrustedProxiesError.invalid(entry: entry).description.contains(entry))
    }

    @Test("req.clientIP on a running server is the socket's peer, X-Forwarded-For ignored by default")
    func requestClientIPIsThePeer() async throws {
        try await withApp { app in
            try app.cumulus.routes(ClientIPRoutes.self)
            let tester = try app.testing(method: .running(port: 0))
            try await tester.test(.GET, "ip", headers: ["X-Forwarded-For": "198.51.100.1"]) { res in
                #expect(["127.0.0.1", "::1"].contains(res.body.string))
            }
        }
    }

    @Test("req.clientIP behind a trusted proxy is the forwarded client")
    func requestClientIPBehindATrustedProxy() async throws {
        try await withApp { app in
            app.cumulus.trustedProxies = try TrustedProxies("127.0.0.1, ::1")
            try app.cumulus.routes(ClientIPRoutes.self)
            let tester = try app.testing(method: .running(port: 0))
            try await tester.test(.GET, "ip", headers: ["X-Forwarded-For": "198.51.100.1"]) { res in
                #expect(res.body.string == "198.51.100.1")
            }
        }
    }

    @Test("the in-memory tester has no peer, so req.clientIP is nil")
    func inMemoryHasNoPeer() async throws {
        try await withApp { app in
            try app.cumulus.routes(ClientIPRoutes.self)
            try await app.testing().test(.GET, "ip") { res in
                #expect(res.body.string == "none")
            }
        }
    }
}
