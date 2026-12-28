import Testing

@testable import CumulusCore

@Suite("ByteSearch")
struct ByteSearchTests {
    /// The obvious search, to compare with.
    private func plain(_ needle: [UInt8], in bytes: [UInt8], from start: Int) -> Range<Int>? {
        guard bytes.count >= needle.count, start <= bytes.count - needle.count else { return nil }
        for offset in start...(bytes.count - needle.count)
        where Array(bytes[offset..<(offset + needle.count)]) == needle {
            return offset..<(offset + needle.count)
        }
        return nil
    }

    @Test("finds the first match at or after the start, and nothing past the end")
    func edges() {
        let bytes = Array("ab\r\n--x..\r\n--x".utf8)
        let needle = Array("\r\n--x".utf8)
        #expect(ByteSearch.firstRange(of: needle, in: bytes) == 2..<7)
        #expect(ByteSearch.firstRange(of: needle, in: bytes, from: 2) == 2..<7)
        #expect(ByteSearch.firstRange(of: needle, in: bytes, from: 3) == 9..<14)
        #expect(ByteSearch.firstRange(of: needle, in: bytes, from: 10) == nil)
        #expect(ByteSearch.firstRange(of: needle, in: bytes, from: 500) == nil)
        #expect(ByteSearch.firstRange(of: needle, in: needle) == 0..<5)
        #expect(ByteSearch.firstRange(of: needle, in: Array(needle.dropLast())) == nil)
        #expect(ByteSearch.firstRange(of: needle, in: []) == nil)
    }

    @Test("agrees with the obvious search on every string of up to 7 bytes over a small alphabet")
    func agrees() {
        let alphabet = Array("\r\n-".utf8)
        let needles = ["\r", "\r\n", "\r\r", "\r\n-", "\r\r\n", "-\r-"].map { Array($0.utf8) }
        var strings: [[UInt8]] = [[]]
        var mismatches = 0
        for _ in 0...7 {
            for bytes in strings {
                for needle in needles {
                    for start in 0...(bytes.count + 1)
                    where ByteSearch.firstRange(of: needle, in: bytes, from: start)
                        != plain(needle, in: bytes, from: start)
                    {
                        mismatches += 1
                    }
                }
            }
            strings = strings.flatMap { string in alphabet.map { string + [$0] } }
        }
        #expect(mismatches == 0)
    }
}
