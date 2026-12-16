import Vapor

extension Request {
    /// The client's IP address: the socket's peer, or, when the peer is one
    /// of `app.cumulus.trustedProxies`, the rightmost untrusted
    /// `X-Forwarded-For` hop (ADR 0070 decision 6). `nil` when the request
    /// has no peer address, as in the in-memory tester.
    ///
    /// Rails analogue: `request.remote_ip`. Vapor's `req.peerAddress` is not
    /// used: it believes a forwarding header from any peer, so any client
    /// could choose its own address. `Forwarded` is not read.
    ///
    /// ```swift
    /// session.ipAddress = req.clientIP
    /// ```
    public var clientIP: String? {
        TrustedProxies.clientIP(
            peer: remoteAddress?.ipAddress, forwardedFor: headers[.xForwardedFor],
            trusted: application.cumulus.trustedProxies)
    }
}
