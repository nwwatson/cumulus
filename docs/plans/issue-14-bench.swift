// Escaper benchmark for #14's acceptance criterion 1 / #37's "Benchmark
// note": that HTMLBuffer appends without a per-interpolation `String`
// allocation. Rebuilt for #38 criterion 3 after the harness from #37 was
// not committed.
//
// What it measures: one render = 2,000 static chunks interleaved with 2,000
// escaped interpolations (each containing all five escape characters and
// non-ASCII), rendered 1,000 times under `ContinuousClock`, for two
// implementations built into one warmed binary and run in interleaved
// passes so neither gets a cold-cache or scheduling advantage:
//
//   - "current": the real `Sources/CumulusView/HTMLBuffer.swift` — `[UInt8]`
//     storage, escapes directly into it.
//   - "legacy": `LegacyHTMLBuffer` below, the pre-#37 implementation at
//     `4e1b963:Sources/CumulusView/HTMLBuffer.swift` (String storage,
//     `reserveCapacity(1024)`, a `Character`-walk `escape`), inlined
//     verbatim (minus `public`, minus its `SafeHTML` overload, which the
//     bench does not use) because it is frozen history, not live code.
//
// Run from the repo root (`.build/` is gitignored):
//
//   mkdir -p .build && swiftc -O -swift-version 6 -strict-concurrency=complete -parse-as-library \
//     Sources/CumulusView/HTMLBuffer.swift Sources/CumulusView/SafeHTML.swift \
//     docs/plans/issue-14-bench.swift -o .build/issue-14-bench && .build/issue-14-bench
//
// This is deliberately a bare `swiftc` invocation, not a SwiftPM benchmark
// target: the issue that filed this criterion says a benchmark target needs
// an ADR, and compiling the real target sources directly (rather than a
// scratch package that imports CumulusView as a module) means the harness
// measures whatever shipped in HTMLBuffer.swift, with zero build-system
// coupling — it needs no package build, only the output directory
// (`mkdir -p .build`, a no-op once SwiftPM has created it). `-parse-as-
// library` is what lets this file, which is not named `main.swift`, carry
// the `@main` entry point when compiled together with the target's other
// sources; without it `swiftc` refuses top-level code outside
// `main.swift`. Because this is not a package target, it must be
// recompiled with the command above after any change — `swift run` does
// not see it.
//
// HTMLBuffer.swift's own dependencies are exactly `SafeHTML.swift` today;
// if that ever changes, the run line above must grow with it.
//
// The numbers below are not #37's 214,890 bytes / 10.2× unless this file's
// interpolated content happens to reproduce that byte count exactly — it
// does not, and matching it is not the point. The point is that the method
// is rerunnable; report whatever this measures on the machine it ran on.

/// The pre-#37 buffer (`4e1b963:Sources/CumulusView/HTMLBuffer.swift`),
/// frozen as the baseline this benchmark compares against. Do not "fix" it
/// to match the current implementation — the whole point is that it is what
/// it was.
struct LegacyHTMLBuffer {
    private(set) var content: String

    init() {
        self.content = ""
        self.content.reserveCapacity(1024)
    }

    mutating func raw(_ html: String) {
        content += html
    }

    mutating func text(_ string: String) {
        content += Self.escape(string)
    }

    static func escape(_ string: String) -> String {
        var output = ""
        output.reserveCapacity(string.count)
        for character in string {
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&#39;"
            default: output.append(character)
            }
        }
        return output
    }
}

/// Whole-duration seconds, for taking a ratio — `Duration.components`
/// splits into (seconds, attoseconds) and the attoseconds field alone is
/// only the sub-second remainder, not the total.
private func duration(_ value: Duration) -> Double {
    let components = value.components
    return Double(components.seconds) + Double(components.attoseconds) / 1e18
}

@main
struct Bench {
    static let chunkCount = 2_000
    static let renderCount = 1_000
    static let warmupCount = 50

    /// All five escape characters plus non-ASCII either side of one, so the
    /// UTF-8 scan in the current implementation cannot get away with never
    /// straddling a multi-byte scalar.
    static let interpolated = "a & b < c > d \" e ' f é 日本語 😀"

    static func renderCurrent() -> String {
        var buffer = HTMLBuffer()
        for _ in 0..<chunkCount {
            buffer.raw("<div class=\"item\" data-x='y'>")
            buffer.text(interpolated)
        }
        return buffer.content
    }

    static func renderLegacy() -> String {
        var buffer = LegacyHTMLBuffer()
        for _ in 0..<chunkCount {
            buffer.raw("<div class=\"item\" data-x='y'>")
            buffer.text(interpolated)
        }
        return buffer.content
    }

    static func main() {
        let current = renderCurrent()
        let legacy = renderLegacy()
        precondition(current == legacy, "current and legacy renders diverged — not a fair comparison")

        for _ in 0..<warmupCount {
            _ = renderCurrent()
            _ = renderLegacy()
        }

        let clock = ContinuousClock()
        var currentTotal = Duration.zero
        var legacyTotal = Duration.zero
        for _ in 0..<renderCount {
            currentTotal += clock.measure { _ = renderCurrent() }
            legacyTotal += clock.measure { _ = renderLegacy() }
        }

        let bytes = current.utf8.count
        let ratio = duration(legacyTotal) / duration(currentTotal)

        print("chunks=\(chunkCount) renders=\(renderCount) bytes-per-render=\(bytes)")
        print("current: total=\(currentTotal) per-render=\(currentTotal / renderCount)")
        print("legacy:  total=\(legacyTotal) per-render=\(legacyTotal / renderCount)")
        print("legacy / current = \(ratio)x")
    }
}
