import Testing

@testable import CumulusData

@Embedded
private struct Glaze {
    var colour = "clear"
}

@Model("pots")
private struct Pot {
    var id: ObjectID
    var glaze: Glaze?
}

// The trap fires in every configuration, so the exit half is unconditional.
// A `preconditionFailure` message prints in debug builds only (ADR 0021), so
// the stderr assertion is a debug-configuration pin.
@Suite("Unresolvable KeyPath trap")
struct PredicateTrapTests {
    @Test("Predicate.path traps on a path through an optional @Embedded")
    func pathThroughAnOptionalEmbeddedTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Predicate<Pot>.path(\Pot.glaze?.colour)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Pot has no stored field for"))
        #else
            _ = result
        #endif
    }

    @Test("the == operator reaches the same trap")
    func operatorThroughAnOptionalEmbeddedTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = \Pot.glaze?.colour == "blue"
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Pot has no stored field for"))
        #else
            _ = result
        #endif
    }
}
