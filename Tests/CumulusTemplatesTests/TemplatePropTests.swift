import Foundation
import Testing

@testable import CumulusTemplates

/// The `@template(…)` prop splitter in isolation.
///
/// It is the one place in this compiler that has to split Swift *type* syntax
/// with no Swift parser behind it — nested generics, function arrows and
/// tuples all hide commas — so it gets its own suite, the way
/// `SwiftSourceScannerTests` isolates the lexer's risky unit.
@Suite("Template props")
struct TemplatePropTests {
    private static let origin = SourcePosition(line: 1, column: 11, offset: 10)

    private func props(_ source: String) throws -> [TemplateProp] {
        try TemplateProp.parseList(source, startingAt: Self.origin)
    }

    private func error(_ source: String) throws -> ParseError {
        try #require(
            #expect(throws: ParseError.self) {
                _ = try TemplateProp.parseList(source, startingAt: Self.origin)
            }
        )
    }

    @Test func anEmptyHeaderDeclaresNoProps() throws {
        #expect(try props("").isEmpty)
        #expect(try props("   ").isEmpty)
    }

    /// `render` is deliberately not a reserved label; this test shows the
    /// parser accepts it, and
    /// `SourceLocationTests.aRenderPropCompilesAgainstTheGeneratedMethod`
    /// shows the generated Swift compiles beside `render(into:context:)`.
    @Test func splitsTheIssueExample() throws {
        let parsed = try props(
            "post: Post, currentUser: User?, tags: [String], "
                + "index: Dictionary<String, [Int]>, render: (Int) -> String"
        )
        #expect(parsed.map(\.label) == ["post", "currentUser", "tags", "index", "render"])
        #expect(
            parsed.map(\.type) == [
                "Post", "User?", "[String]", "Dictionary<String, [Int]>", "(Int) -> String",
            ])
        #expect(parsed.map(\.isOptional) == [false, true, false, false, false])
    }

    @Test func commasNestedInsideTypesDoNotSplit() throws {
        #expect(try props("pair: (Int, String)").map(\.type) == ["(Int, String)"])
        #expect(try props("byID: [String: Post]").map(\.type) == ["[String: Post]"])
        #expect(
            try props("f: (Int, String) -> Bool").map(\.type) == ["(Int, String) -> Bool"]
        )
        #expect(
            try props("m: Dictionary<String, Array<Dictionary<Int, String>>>").count == 1
        )
        #expect(try props("f: (Int) -> (String, Bool)").count == 1)
    }

    @Test func aCommentCannotHideACommaEither() throws {
        let parsed = try props("post: Post /* a, b */, user: User")
        #expect(parsed.map(\.label) == ["post", "user"])
    }

    @Test func aCommaInsideAStringLiteralDoesNotSplit() throws {
        // The only way a string literal reaches a prop list is a default
        // value, which is rejected — but it must be rejected as *one* prop,
        // which is what proves the comma stayed hidden.
        #expect(
            try error(#"a: String, b: String = "x, y""#)
                == .propDefaultValueUnsupported(
                    label: "b",
                    position: SourcePosition(line: 1, column: 22, offset: 21)
                )
        )
    }

    @Test func trailingCommasAndWhitespaceAreTolerated() throws {
        #expect(try props("post: Post,").map(\.label) == ["post"])
        let spaced = try props("  post :  Post  ,\n  currentUser:User?  ")
        #expect(spaced.map(\.label) == ["post", "currentUser"])
        #expect(spaced.map(\.type) == ["Post", "User?"])
    }

    @Test(
        arguments: [
            ("User?", true),
            ("[User]?", true),
            ("[User?]", false),
            ("Optional<User>", true),
            ("Swift.Optional<User>", true),
            ("(Int, String)?", true),
            ("T?", true),
            ("User!", false),
            ("Post", false),
            ("[String: Post?]", false),
            ("Optional < User >", false),
            ("Swift.Optional<User>.Type", false),
            ("User?.Type", false),
            ("[Optional<User>]", false),
            ("Dictionary<String, User?>", false),
            ("(User?)", false),
            ("(Optional<User>)", false),
        ] as [(String, Bool)]
    )
    func optionalityIsDecidedTextually(_ row: (type: String, isOptional: Bool)) throws {
        let parsed = try props("value: \(row.type)")
        #expect(parsed.count == 1)
        #expect(parsed.first?.isOptional == row.isOptional, "\(row.type)")
    }

    @Test func propsCarryTheirOwnPositions() throws {
        let parsed = try props("post: Post, currentUser: User?")
        #expect(parsed.map(\.position.description) == ["1:11", "1:23"])
        #expect(parsed.map(\.position.offset) == [10, 22])
    }

    @Test func aPropOnALaterLineKeepsThatLinesOwnColumn() throws {
        let parsed = try props("post: Post,\n  user: User")
        #expect(parsed.map(\.position.description) == ["1:11", "2:3"])
    }

    @Test func aPropWithNoTypeIsADiagnostic() throws {
        #expect(try error("post") == .malformedProp(source: "post", position: Self.origin))
        #expect(try error("post:") == .propMissingType(label: "post", position: Self.origin))
        #expect(
            try error("post Post") == .malformedProp(source: "post Post", position: Self.origin)
        )
    }

    /// Unreachable through the lexer, which scans the same list first and
    /// reports the literal itself, but reachable through this public entry
    /// point: the entry is not a `label: Type`, whatever the literal did.
    @Test func anUnbalancedLiteralIsAMalformedProp() throws {
        #expect(
            try error(#"title: "unterminated"#)
                == .malformedProp(source: #"title: "unterminated"#, position: Self.origin)
        )
    }

    @Test func anEmptyEntryIsADiagnostic() throws {
        #expect(
            try error("post: Post,, user: User")
                == .malformedProp(
                    source: "",
                    position: SourcePosition(line: 1, column: 22, offset: 21)
                )
        )
    }

    @Test func aDefaultValueIsRejectedOutright() throws {
        #expect(
            try error("limit: Int = 3")
                == .propDefaultValueUnsupported(label: "limit", position: Self.origin)
        )
    }

    @Test func childrenIsReservedForTheSlot() throws {
        #expect(try props("children: Slot").map(\.type) == ["Slot"])
        #expect(
            try error("children: String")
                == .reservedPropName(label: "children", position: Self.origin)
        )
    }

    /// ADR 0009: a named slot is optional, so a plain `Slot` on any label but
    /// `children` is refused with a message that suggests `Slot?`.
    @Test func aPlainSlotPropIsRefused() throws {
        let thrown = try error("head: Slot")
        #expect(thrown == .plainSlotProp(label: "head", position: Self.origin))
        #expect(thrown.message.contains("head: Slot?"))
    }

    @Test func anOptionalSlotPropParses() throws {
        let parsed = try props("head: Slot?")
        #expect(parsed.map(\.type) == ["Slot?"])
        #expect(parsed.first?.isOptional == true)
    }

    /// The generated `render` declares `var layout = …` for `@layout(…)`, so a
    /// prop of that name would be shadowed; unlike `children`, no type rescues
    /// it.
    @Test func layoutIsReservedForTheLayoutValue() throws {
        #expect(
            try error("layout: String")
                == .reservedPropName(label: "layout", position: Self.origin)
        )
        #expect(
            try error("layout: Slot")
                == .reservedPropName(label: "layout", position: Self.origin)
        )
    }

    /// `render(into buffer: inout HTMLBuffer, context: RenderContext)`
    /// declares both names as its own parameters in every generated
    /// template, whatever the prop's type — including the parameter's own
    /// type.
    @Test func bufferAndContextAreReservedForRendersParameters() throws {
        #expect(
            try error("buffer: String")
                == .reservedPropName(label: "buffer", position: Self.origin)
        )
        #expect(
            try error("buffer: HTMLBuffer")
                == .reservedPropName(label: "buffer", position: Self.origin)
        )
        #expect(
            try error("context: String")
                == .reservedPropName(label: "context", position: Self.origin)
        )
        #expect(
            try error("context: RenderContext")
                == .reservedPropName(label: "context", position: Self.origin)
        )
    }

    /// A label that merely contains the reserved word is unaffected — the
    /// reservation is on the whole label, not a substring.
    @Test func aLabelContainingAReservedWordStillParses() throws {
        #expect(try props("bufferSize: Int").map(\.label) == ["bufferSize"])
        #expect(try props("contextName: String").map(\.label) == ["contextName"])
    }

    /// `ParseError.message`'s `reservedPropName` arm picks its reason by an
    /// inner `switch label` with a `default:` that falls through to the
    /// `layout` wording; nothing stops a future label added to
    /// `reservedLabels` from missing its own arm and silently getting that
    /// text. Deriving `reservedLabels` from a `[label: reason]` table would
    /// make the mistake impossible rather than loud, but it moves the
    /// `layout` reason string out of `ParseError.message` into
    /// `TemplateProp`, splits one message across two files, and forces the
    /// `default:` arm into a `fatalError`/`Optional` unwrap — more code, and
    /// a source change to a file whose bytes the goldens pin, for a
    /// three-entry set. This test is the cheaper guard: it fails loudly, by
    /// naming the offending label, the moment a new reserved label's message
    /// does not mention itself or borrows `layout`'s `@layout(…)` clause.
    @Test func everyReservedLabelGetsItsOwnReason() throws {
        for label in TemplateProp.reservedLabels {
            let thrown = try error("\(label): String")
            #expect(thrown == .reservedPropName(label: label, position: Self.origin))
            let message = thrown.message
            #expect(message.contains("'\(label)'"), "\(label): \(message)")
            #expect(
                message.contains("@layout(…)") == (label == "layout"),
                "\(label): \(message)"
            )
        }
    }
}
