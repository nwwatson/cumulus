// NIOCore for `SocketAddress(ipAddress:port:)`, which Vapor does not
// re-export; swift-nio is already in the graph through Vapor.
import NIOCore
import Vapor

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// The proxies whose `X-Forwarded-For` the app believes: addresses and
/// CIDR ranges (ADR 0070 decision 6). ``Request/clientIP`` reads the
/// header only when the socket's peer is one of them.
///
/// Rails analogue: `config.action_dispatch.trusted_proxies`. The
/// divergence: Rails trusts private ranges by default; here the default is
/// none, so a container neighbour on a private network is not believed and
/// the deploy names its proxy.
///
/// ```swift
/// // configure.swift — the client address behind kamal-proxy.
/// app.cumulus.trustedProxies = try TrustedProxies(Environment.get("TRUSTED_PROXIES") ?? "")
/// ```
public struct TrustedProxies: Sendable {
    /// One trusted address or range: its bytes (4 or 16) and how many
    /// leading bits must match.
    struct Range: Sendable, Equatable {
        var bytes: [UInt8]
        var prefix: Int

        func contains(_ address: [UInt8]) -> Bool {
            guard address.count == bytes.count else { return false }
            var remaining = prefix
            for index in bytes.indices where remaining > 0 {
                let bits = min(remaining, 8)
                let mask = UInt8(truncatingIfNeeded: 0xFF << (8 - bits))
                if address[index] & mask != bytes[index] & mask { return false }
                remaining -= bits
            }
            return true
        }
    }

    let ranges: [Range]

    /// No proxy: the socket's peer is always the client.
    static let none = TrustedProxies(ranges: [])

    private init(ranges: [Range]) {
        self.ranges = ranges
    }

    /// Parses a comma-separated list of IPv4 and IPv6 addresses and CIDR
    /// ranges: `"172.16.0.0/12, 10.0.0.5"`. Blank entries are skipped, so
    /// `""` trusts nothing. An IPv4-mapped IPv6 entry (`::ffff:10.0.0.5`) is
    /// read as its IPv4 address.
    ///
    /// Throws ``TrustedProxiesError/invalid(entry:)`` for an entry that is
    /// not an address, or whose prefix is not a whole number within the
    /// address's width.
    public init(_ list: String) throws(TrustedProxiesError) {
        var ranges: [Range] = []
        for raw in list.split(separator: ",") {
            let entry = raw.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty else { continue }
            guard let range = Self.range(entry) else { throw .invalid(entry: entry) }
            ranges.append(range)
        }
        self.ranges = ranges
    }

    /// The range an entry names, or `nil` when it is not one.
    private static func range(_ entry: String) -> Range? {
        let parts = entry.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let address = String(parts[0])
        guard let parsed = Self.parse(address) else { return nil }
        let width = parsed.bytes.count * 8
        guard parts.count == 2 else { return Range(bytes: parsed.bytes, prefix: width) }
        guard let written = Int(parts[1]), String(written) == String(parts[1]) else { return nil }
        // A mapped entry's prefix counts the 96 bits of `::ffff:` in front.
        let prefix = parsed.wasMapped ? written - 96 : written
        guard (0...width).contains(prefix) else { return nil }
        return Range(bytes: parsed.bytes, prefix: prefix)
    }

    /// Whether `address` is a trusted proxy. An unparsable address is not.
    func contains(_ address: String) -> Bool {
        guard let parsed = Self.parse(address) else { return false }
        return ranges.contains { $0.contains(parsed.bytes) }
    }

    /// The client's address (ADR 0070 decision 6): `peer` when it is not a
    /// trusted proxy, every forwarding header ignored. When it is,
    /// `forwardedFor` (every `X-Forwarded-For` line, comma-split, trimmed)
    /// is walked from the right, skipping trusted entries: the first
    /// untrusted entry is the client, the leftmost if all are trusted, and
    /// an unparsable entry stops the walk, the last good hop winning. Rails'
    /// `RemoteIp` walks the same way. `nil` with no peer.
    static func clientIP(peer: String?, forwardedFor: [String], trusted: TrustedProxies) -> String? {
        guard let peer else { return nil }
        guard trusted.contains(peer) else { return peer }
        let hops = forwardedFor.flatMap { $0.split(separator: ",") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var client = peer
        for hop in hops.reversed() {
            guard let parsed = parse(hop) else { break }
            client = hop
            if !trusted.ranges.contains(where: { $0.contains(parsed.bytes) }) { return hop }
        }
        return client
    }

    /// `address`'s bytes, 4 for IPv4 and 16 for IPv6, an IPv4-mapped IPv6
    /// address read as its 4 IPv4 bytes; `nil` when it is not an address.
    /// NIO's `SocketAddress` validates it; `inet_pton` gives the bytes, as
    /// `in6_addr`'s field names differ between Darwin and Glibc.
    static func parse(_ address: String) -> (bytes: [UInt8], wasMapped: Bool)? {
        guard (try? SocketAddress(ipAddress: address, port: 0)) != nil else { return nil }
        let family = address.contains(":") ? AF_INET6 : AF_INET
        var bytes = [UInt8](repeating: 0, count: family == AF_INET6 ? 16 : 4)
        let converted = bytes.withUnsafeMutableBytes { buffer in
            inet_pton(family, address, buffer.baseAddress!)
        }
        guard converted == 1 else { return nil }
        if bytes.count == 16, bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return (Array(bytes[12...]), true)
        }
        return (bytes, false)
    }
}

/// Why `TrustedProxies(_:)` refused a list.
///
/// Rails analogue: none; Rails takes `IPAddr` objects and raises
/// `IPAddr::InvalidAddressError` from `IPAddr.new`.
public enum TrustedProxiesError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `entry` is not an IPv4 or IPv6 address, or its `/prefix` is not a
    /// whole number within the address's width.
    case invalid(entry: String)

    public var description: String {
        switch self {
        case .invalid(let entry):
            "\"\(entry)\" is not a trusted proxy: give IPv4 or IPv6 addresses and CIDR ranges, "
                + "separated by commas, such as 172.16.0.0/12, 10.0.0.5."
        }
    }
}

extension Application.Cumulus {
    /// The proxies whose `X-Forwarded-For` ``Request/clientIP`` believes
    /// (ADR 0070 decision 6). Defaults to none: the socket's peer is the
    /// client and every forwarding header is ignored.
    ///
    /// Rails analogue: `config.action_dispatch.trusted_proxies`. The
    /// framework does not read the environment; `configure.swift` does:
    ///
    /// ```swift
    /// app.cumulus.trustedProxies = try TrustedProxies(Environment.get("TRUSTED_PROXIES") ?? "")
    /// ```
    public var trustedProxies: TrustedProxies {
        get { application.storage[TrustedProxiesKey.self] ?? .none }
        nonmutating set { application.storage[TrustedProxiesKey.self] = newValue }
    }
}

private struct TrustedProxiesKey: StorageKey {
    typealias Value = TrustedProxies
}
