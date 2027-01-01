import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// Whether another program holds the port `cumulus dev` serves on. Rails
/// analogue: none; Puma names the taken port itself and `rails server` ends.
///
/// Asked only after the server exited with an error. Asking before the
/// launch would refuse an app whose `configure(_:)` chose another port.
enum PortProbe {
    /// Vapor's default, which `App serve` with no `--port` uses.
    static let defaultPort: UInt16 = 8080

    /// Tries what Vapor's server does: binds `127.0.0.1:port` with
    /// `SO_REUSEADDR`. True only for `EADDRINUSE`, so a probe that fails for
    /// another reason never blames the port. The socket is closed at once.
    static func isTaken(_ port: UInt16) -> Bool {
        #if canImport(Glibc)
            let stream = Int32(SOCK_STREAM.rawValue)
        #else
            let stream = SOCK_STREAM
        #endif
        let descriptor = socket(AF_INET, stream, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = UInt32(0x7f00_0001).bigEndian
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result != 0 && errno == EADDRINUSE
    }
}
