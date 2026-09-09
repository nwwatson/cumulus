import Foundation

@testable import CumulusTemplates

/// A compiler stage a fixture can pin an expectation for.
///
/// Adding a stage is how #4 (codegen) and #14 (render runtime) plug into the
/// harness: add the case, teach `GoldenCompiler.produce` to run it, and the
/// existing discovery, diffing, and update machinery applies unchanged.
enum GoldenStage: String, CaseIterable, Sendable {
    /// Lexer output — the token stream, one token per line.
    case tokens
    /// Codegen output — the generated Swift `Template` struct. Awaits #4.
    case swift
    /// Render output — the HTML the generated template produces. Awaits #14.
    case html

    var filename: String { "expected.\(rawValue)" }

    /// Not a stage: diagnostics are the *failure* channel every stage shares,
    /// so a fixture pins them in one file regardless of which stage threw.
    static let diagnosticsFilename = "expected.diagnostics"
}

/// The seam between the harness and the compiler.
///
/// `produce` returns `nil` for a stage the compiler cannot run yet. That is
/// deliberately distinct from "produced empty output": a fixture pinning a
/// stage that does not exist is a harness failure, not a silent skip.
enum GoldenCompiler {
    static func produce(_ stage: GoldenStage, source: String) throws -> String? {
        switch stage {
        case .tokens:
            return describe(try Lexer(source: source).tokenize())
        case .swift:
            // Awaits #4 — codegen emits no Swift yet.
            return nil
        case .html:
            // Awaits #14 — rendering a fixture means compiling and running the
            // generated Swift, which needs the build plugin (#10) too.
            return nil
        }
    }

    /// One token per line, led by `line:col` and `String(reflecting:)`-quoted
    /// so newlines and tabs stay visible in a PR diff.
    static func describe(_ tokens: [Token]) -> String {
        let lines = tokens.map { token -> String in
            "\(token.position.line):\(token.position.column) \(describe(token.kind))"
        }
        return lines.joined(separator: "\n")
    }

    private static func describe(_ kind: TokenKind) -> String {
        switch kind {
        case .text(let value):
            return "text          \(String(reflecting: value))"
        case .interpolation(let value):
            return "interpolation \(String(reflecting: value))"
        case .templateHeader(let value):
            return "template      \(String(reflecting: value))"
        case .layout(let value):
            return "layout        \(String(reflecting: value))"
        case .children:
            return "children"
        case .directive(let keyword, let control):
            return "directive     @\(keyword.rawValue) \(String(reflecting: control))"
        case .blockOpen:
            return "blockOpen"
        case .blockClose:
            return "blockClose"
        case .componentOpen(let name):
            return "componentOpen \(name)"
        case .componentAttribute(let name, let value):
            switch value {
            case .expression(let expression):
                return "attribute     \(name) expression \(String(reflecting: expression))"
            case .literal(let literal):
                return "attribute     \(name) literal \(String(reflecting: literal))"
            }
        case .componentTagEnd(let selfClosing):
            return "tagEnd        \(selfClosing ? "/>" : ">")"
        case .componentClose(let name):
            return "componentClose \(name)"
        }
    }

    /// How a thrown compiler error is written into `expected.diagnostics`.
    ///
    /// #8 prefixes the template path and adds a source snippet; the format
    /// stays one diagnostic per line so fixtures keep reading well.
    static func describe(_ error: Error) -> String {
        guard let lexError = error as? LexError else {
            return "error: \(error)"
        }
        return "error: \(lexError.position): \(lexError.message)"
    }
}
