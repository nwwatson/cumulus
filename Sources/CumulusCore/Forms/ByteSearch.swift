#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Finds a run of bytes in an array.
///
/// Every byte of an upload passes through this search, twice. The standard
/// library's and Foundation's `firstRange(of:)` give the same answer, but
/// compare through a generic, element by element: reading a 10 MB upload
/// took a second of processor time. `memchr` skips to each candidate.
enum ByteSearch {
    /// Where `needle` first occurs in `bytes`, starting at or after offset
    /// `start`, or `nil` when it does not. `needle` must not be empty, and
    /// `start` must not be negative; a `start` past the end finds nothing.
    static func firstRange(of needle: [UInt8], in bytes: [UInt8], from start: Int = 0) -> Range<Int>? {
        precondition(!needle.isEmpty && start >= 0)
        return bytes.withUnsafeBytes { bytes in
            needle.withUnsafeBytes { needle in
                // Both are non-empty from here on, so both have a base address.
                let lastStart = bytes.count - needle.count
                guard start <= lastStart, let base = bytes.baseAddress, let wanted = needle.baseAddress
                else { return nil }
                var offset = start
                while offset <= lastStart,
                    let hit = memchr(base + offset, Int32(needle[0]), lastStart - offset + 1)
                {
                    let found = UnsafeRawPointer(hit) - base
                    if memcmp(base + found, wanted, needle.count) == 0 {
                        return found..<(found + needle.count)
                    }
                    offset = found + 1
                }
                return nil
            }
        }
    }
}
