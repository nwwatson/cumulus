import Testing

@testable import CumulusTemplates

@Suite("Lexer")
struct LexerTests {
    @Test func tokenizesInterpolation() throws {
        let tokens = try Lexer(source: "<h1>{ post.title }</h1>").tokenize()
        #expect(tokens == [.text("<h1>"), .interpolation("post.title"), .text("</h1>")])
    }

    @Test func handlesNestedBracesInsideExpressions() throws {
        let tokens = try Lexer(source: "{ items.map { $0.name } }").tokenize()
        #expect(tokens == [.interpolation("items.map { $0.name }")])
    }

    @Test func escapedBracesStayLiteralText() throws {
        let tokens = try Lexer(source: #"css: \{ color: red; \}"#).tokenize()
        #expect(tokens == [.text("css: { color: red; }")])
    }

    @Test func unterminatedInterpolationThrows() {
        #expect(throws: LexError.self) {
            _ = try Lexer(source: "<h1>{ post.title").tokenize()
        }
    }

    @Test func unmatchedClosingBraceThrows() {
        #expect(throws: LexError.self) {
            _ = try Lexer(source: "oops }").tokenize()
        }
    }
}
