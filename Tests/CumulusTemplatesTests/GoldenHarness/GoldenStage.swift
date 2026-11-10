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
    /// Parser output — the AST, one node per line, nested by indentation.
    case ast
    /// Codegen output — the generated Swift `Template` struct.
    case swift
    /// Render output — the HTML the generated template produces. Never
    /// produced: rendering needs the generated Swift compiled and run, which
    /// this target cannot do. Rendered proof lives in
    /// `CumulusViewTests/CompiledGoldens` and `CumulusFixturesTests`.
    case html

    var filename: String { "expected.\(rawValue)" }

    /// Not a stage: diagnostics — errors and warnings alike — are the channel
    /// every stage shares, so a fixture pins them in one file regardless of
    /// which stage reported them.
    static let diagnosticsFilename = "expected.diagnostics"
}

/// The seam between the harness and the compiler.
///
/// `produce` returns `nil` for a stage the compiler cannot run yet — or did
/// not reach, because an earlier stage reported an error. That is
/// deliberately distinct from "produced empty output": a fixture pinning a
/// stage that does not exist is a harness failure, not a silent skip.
enum GoldenCompiler {
    /// The driver run once per fixture: its `swift` is the Swift stage and its
    /// diagnostics are the fixture's `expected.diagnostics`. The type is named
    /// from `fixture.viewPath` — the fixture's own name, or a subdirectory
    /// companion's fixture-relative path (`layouts/public.html` →
    /// `Layouts.Public`). The pragmas and diagnostics carry `path(of:)`
    /// instead, not `<name>/input.html` and not the view path: a
    /// `#sourceLocation(file:)` whose last path component repeats inside one
    /// module warns about a clashing `#fileID`, and every fixture's input is
    /// `input.<ext>`.
    static func compile(_ fixture: GoldenFixture, source: String) -> TemplateCompiler.Result {
        TemplateCompiler(
            source: source,
            path: fixture.viewPath,
            pragmaFile: path(of: fixture),
            diagnosticsFile: path(of: fixture)
        ).compile()
    }

    /// The file name every diagnostic and pragma carries: `<fixture>.<ext>`
    /// with the input's own extension (`xml-feed.rss`;
    /// `layout-basic/layouts/public.html` for a subdirectory companion,
    /// unique in the module).
    static func path(of fixture: GoldenFixture) -> String {
        "\(fixture.name).\(fixture.inputExtension)"
    }

    /// The token and AST stages lex in `format` — the one the driver read from
    /// the fixture's view path — so they describe what the driver saw: a
    /// non-HTML stream already trimmed, a `.txt` one lexed with the markup
    /// scanner off.
    static func produce(
        _ stage: GoldenStage,
        source: String,
        format: TemplateFormat,
        compiled: TemplateCompiler.Result
    ) -> String? {
        let lexer = Lexer(source: source, format: format)
        switch stage {
        case .tokens:
            // A throw only means the stage is unavailable: the driver has
            // already reported it as a diagnostic.
            return (try? lexer.tokenize()).map { describe($0) }
        case .ast:
            return (try? Parser(tokens: try lexer.tokenize()).parse()).map { describe($0) }
        case .swift:
            return compiled.swift
        case .html:
            // Rendering a fixture means compiling and running the generated
            // Swift, which this target cannot do; `CompiledGoldens` and
            // `CumulusFixturesTests` render instead.
            return nil
        }
    }

    /// One token per line, led by `line:col` and `String(reflecting:)`-quoted
    /// so newlines and tabs stay visible in a PR diff. A raw-Swift payload
    /// (`@template`, `@layout`, `@slot`, `@fill`) shows a second `line:col`
    /// before its source: that is where the payload itself starts, which is
    /// what prop positions are measured from and need not be on the token's
    /// own line.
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
        case .templateHeader(let raw):
            return "template      \(raw.position) \(String(reflecting: raw.source))"
        case .layout(let raw):
            return "layout        \(raw.position) \(String(reflecting: raw.source))"
        case .children:
            return "children"
        case .slot(let raw):
            return "slot          \(raw.position) \(String(reflecting: raw.source))"
        case .fill(let raw):
            return "fill          \(raw.position) \(String(reflecting: raw.source))"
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

    /// One node per line, led by `line:col` and indented by nesting depth, so
    /// a tree reads as a tree in a PR diff. Swift payloads are
    /// `String(reflecting:)`-quoted, exactly as the token stage quotes them.
    static func describe(_ ast: TemplateAST) -> String {
        var lines: [String] = []
        describe(ast.nodes, depth: 0, into: &lines)
        return lines.joined(separator: "\n")
    }

    private static func describe(_ nodes: [TemplateNode], depth: Int, into lines: inout [String]) {
        for node in nodes {
            switch node.kind {
            case .text(let value):
                lines.append(line(node.position, depth, "text", String(reflecting: value)))
            case .interpolation(let swift):
                lines.append(line(node.position, depth, "interpolation", String(reflecting: swift)))
            case .layout(let swift):
                lines.append(line(node.position, depth, "layout", String(reflecting: swift)))
            case .children:
                lines.append(line(node.position, depth, "children", ""))
            case .slot(let name):
                lines.append(line(node.position, depth, "slot", name))
            case .fill(let name, let children):
                lines.append(line(node.position, depth, "fill", name))
                describe(children, depth: depth + 1, into: &lines)
            case .header(let props):
                lines.append(line(node.position, depth, "template", ""))
                for prop in props {
                    lines.append(
                        line(
                            prop.position,
                            depth + 1,
                            "prop",
                            "\(prop.label): \(prop.type)\(prop.isOptional ? " optional" : "")"
                        )
                    )
                }
            case .directive(let keyword, let condition, let children, let elseBranch):
                lines.append(
                    line(
                        node.position, depth, "directive",
                        "@\(keyword.rawValue) \(String(reflecting: condition))")
                )
                describe(children, depth: depth + 1, into: &lines)
                describe(elseBranch, depth: depth, into: &lines)
            case .component(let name, let attributes, let children):
                lines.append(line(node.position, depth, "component", name))
                for attribute in attributes {
                    lines.append(
                        line(attribute.position, depth + 1, "attribute", describe(attribute))
                    )
                }
                describe(children, depth: depth + 1, into: &lines)
            }
        }
    }

    /// Arms sit at the directive's own indentation, the way `} else if {`
    /// does in Swift, so a chain reads as one construct.
    private static func describe(_ branch: ElseBranch?, depth: Int, into lines: inout [String]) {
        switch branch {
        case nil:
            return
        case .elseIf(let condition, let children, let next, let position):
            lines.append(line(position, depth, "elseIf", String(reflecting: condition)))
            describe(children, depth: depth + 1, into: &lines)
            describe(next, depth: depth, into: &lines)
        case .elseBlock(let children, let position):
            lines.append(line(position, depth, "else", ""))
            describe(children, depth: depth + 1, into: &lines)
        }
    }

    private static func describe(_ attribute: ComponentAttribute) -> String {
        switch attribute.value {
        case .expression(let expression):
            return "\(attribute.name) expression \(String(reflecting: expression))"
        case .literal(let literal):
            return "\(attribute.name) literal \(String(reflecting: literal))"
        }
    }

    private static func line(
        _ position: SourcePosition,
        _ depth: Int,
        _ kind: String,
        _ detail: String
    ) -> String {
        let indent = String(repeating: "  ", count: depth)
        let padding = kind.count < 13 ? String(repeating: " ", count: 13 - kind.count) : ""
        let body = detail.isEmpty ? kind : "\(kind)\(padding) \(detail)"
        return "\(position.line):\(position.column) \(indent)\(body)"
    }
}
