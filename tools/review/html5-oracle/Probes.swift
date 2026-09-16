import Foundation
import Testing

@testable import CumulusTemplates

// Review-3 scratch probes. Not part of the PR; deleted after the run.

private let outDir =
    "/private/tmp/claude-501/-Users-nicholaswatson-Projects-full-stack-vapor-cumulus--claude-worktrees-issue-5-implementation-bc7b20/7104e0f3-1339-4a50-8bb1-bb77fefa3b1d/scratchpad"

private func compile(_ source: String) throws -> String {
    let tokens = try Lexer(source: source).tokenize()
    let ast = try Parser(tokens: tokens).parse()
    return try TemplateCodegen(ast: ast, typeName: "T", sourceFile: "t.html").emit()
}

// MARK: Mini interpreter over emitted Swift

private indirect enum Node {
    case raw(String)
    case text(String)
    case branch(arms: [[Node]], hasElse: Bool)
    case loop([Node])
}

private func decodeLiteral(_ lit: String) -> String {
    // lit is `"..."`
    var s = Substring(lit.dropFirst().dropLast())
    var out = ""
    while let c = s.first {
        s = s.dropFirst()
        if c != "\\" {
            out.append(c)
            continue
        }
        let e = s.first!
        s = s.dropFirst()
        switch e {
        case "\\": out.append("\\")
        case "\"": out.append("\"")
        case "n": out.append("\n")
        case "r": out.append("\r")
        case "t": out.append("\t")
        case "0": out.append("\0")
        case "u":
            s = s.dropFirst()  // {
            var hex = ""
            while let h = s.first, h != "}" {
                hex.append(h)
                s = s.dropFirst()
            }
            s = s.dropFirst()
            out.unicodeScalars.append(Unicode.Scalar(UInt32(hex, radix: 16)!)!)
        default: out.append(e)
        }
    }
    return out
}

private func parseEmitted(_ swift: String) -> [Node] {
    var lines = swift.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let start = lines.firstIndex { $0.contains("func render(into") }!
    lines = Array(lines[(start + 1)...])
    // frames: (kind, arms, hasElse)
    var stack: [(kind: String, arms: [[Node]], hasElse: Bool)] = [("root", [[]], false)]
    for rawLine in lines {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#sourceLocation") || line.isEmpty { continue }
        if line.hasPrefix("buffer.raw(") {
            let lit = String(line.dropFirst("buffer.raw(".count).dropLast())
            stack[stack.count - 1].arms[stack[stack.count - 1].arms.count - 1].append(.raw(decodeLiteral(lit)))
        } else if line.hasPrefix("buffer.text(") {
            let expr = String(line.dropFirst("buffer.text(".count).dropLast())
            stack[stack.count - 1].arms[stack[stack.count - 1].arms.count - 1].append(.text(expr))
        } else if line.hasPrefix("if ") && line.hasSuffix("{") {
            stack.append(("if", [[]], false))
        } else if line.hasPrefix("} else if ") && line.hasSuffix("{") {
            stack[stack.count - 1].arms.append([])
        } else if line == "} else {" {
            stack[stack.count - 1].arms.append([])
            stack[stack.count - 1].hasElse = true
        } else if (line.hasPrefix("for ") || line.hasPrefix("while ")) && line.hasSuffix("{") {
            stack.append(("loop", [[]], false))
        } else if line == "}" {
            if stack.count == 1 { break }  // end of render
            let frame = stack.removeLast()
            let node: Node =
                frame.kind == "loop" ? .loop(frame.arms[0]) : .branch(arms: frame.arms, hasElse: frame.hasElse)
            stack[stack.count - 1].arms[stack[stack.count - 1].arms.count - 1].append(node)
        } else {
            fatalError("unparsed emitted line: \(line)")
        }
    }
    return stack[0].arms[0]
}

private func escape(_ s: String) -> String {
    var o = ""
    for c in s {
        switch c {
        case "&": o += "&amp;"
        case "<": o += "&lt;"
        case ">": o += "&gt;"
        case "\"": o += "&quot;"
        case "'": o += "&#39;"
        default: o.append(c)
        }
    }
    return o
}

private struct Hit {
    let prefix: String
    let expr: String
    let state: MarkupContext.State
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func execute(
    _ nodes: [Node],
    payload: (String) -> String,
    rng: inout SplitMix,
    out: inout String,
    hits: inout [Hit]
) {
    for node in nodes {
        switch node {
        case .raw(let s):
            out += s
        case .text(let expr):
            var ctx = MarkupContext()
            ctx.scan(out)
            hits.append(Hit(prefix: out, expr: expr, state: ctx.state))
            out += escape(payload(expr))
        case .branch(let arms, let hasElse):
            let choices = arms.count + (hasElse ? 0 : 1)
            let pick = Int(rng.next() % UInt64(choices))
            if pick < arms.count {
                execute(arms[pick], payload: payload, rng: &rng, out: &out, hits: &hits)
            }
        case .loop(let body):
            let n = Int(rng.next() % 4)
            for _ in 0..<n {
                execute(body, payload: payload, rng: &rng, out: &out, hits: &hits)
            }
        }
    }
}

private func isSafe(_ state: MarkupContext.State) -> Bool {
    switch state {
    case .text, .comment, .rawText, .quotedValue: return true
    default: return false
    }
}

@Suite("ZZ review 3 probes", .serialized)
struct ZZReview3Probes {
    // MARK: 1. Reproductions through the full pipeline, rendered with hostile values.

    @Test("reproductions")
    func reproductions() throws {
        let cases: [(String, String)] = [
            // comment-prefix positions: runtime string completes `<!--`
            ("decl-open-then-dashes", "<!{ x }--> <a href={ z }>"),
            ("decl-open-then-gt-then-quoted-closer", "<!{ x } > <a title=\"--> <b href={ z }>\""),
            ("comment-start-dash", "<!-{ x }-> <a href={ z }>"),
            // comment grammar divergences with no interpolation in the prefix
            ("abrupt-empty-comment", "<!--> <a href={ z }>"),
            ("abrupt-empty-comment-dash", "<!---> <a href={ z }>"),
            ("bang-close", "<!-- x --!> <a href={ z }>"),
            // `=` with no attribute name before it
            ("eq-after-space", "<a ={ z }>"),
            ("eq-after-tagname", "<a={ z }>"),
            ("eq-after-slash", "<a/={ z }>"),
            ("eq-after-quoted-value", "<a x=\"y\"={ z }>"),
            // element name positions (expected: refused)
            ("elem-open", "<{ tag }>"),
            ("elem-close", "</{ tag }>"),
            ("elem-partial", "<h{ level }>"),
            ("elem-h1", "<h1{ x }>"),
            // `<` + interpolation where it must stay legal
            ("lt-in-script", "<script>if (a <{ x }) {}</script>"),
            ("lt-in-comment", "<!-- <{ x } -->"),
            ("lt-space", "a < { x }"),
            ("question", "<?{ x }> <a href={ z }>"),
            ("closing-space", "</ { x }> <a href={ z }>"),
            ("decl-open-only", "<!{ x }> <a href={ z }>"),
            // other odd ones
            ("cdata", "<svg><![CDATA[ a > <a href={ z }> ]]></svg>"),
            ("scripts-not-closer", "<script>x</scripts><a href={ z }>{ y }</script>"),
            ("textarea", "<textarea><a href={ z }></textarea>"),
            ("style-upper", "<style>a</STYLE><a href={ z }>"),
        ]
        var report = ""
        var jsonLines = ""
        for (name, src) in cases {
            report += "### \(name)\n\(src)\n"
            do {
                let swift = try compile(src)
                let body = swift.split(separator: "\n").filter {
                    $0.contains("buffer.") || $0.contains("if ") || $0.contains("for ") || $0.contains("}")
                }.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                report += "COMPILED:\n\(body)\n"
                let nodes = parseEmitted(swift)
                // hostile values: x tries several; z is the attribute payload
                for xValue in ["", "--", "foo", "DOCTYPE", "-"] {
                    var rng = SplitMix(state: 1)
                    var out = ""
                    var hits: [Hit] = []
                    execute(
                        nodes,
                        payload: { expr in
                            switch expr {
                            case "x": return xValue
                            case "z": return "zz onxx=alert(1)"
                            default: return "yy onyy=1"
                            }
                        }, rng: &rng, out: &out, hits: &hits)
                    let states = hits.map { "\($0.expr):\($0.state)" }.joined(separator: " ")
                    report += "  x=\(xValue.debugDescription) -> \(out.debugDescription)  states[\(states)]\n"
                    let obj: [String: String] = ["name": name, "x": xValue, "html": out]
                    let data = try JSONSerialization.data(withJSONObject: obj)
                    jsonLines += String(decoding: data, as: UTF8.self) + "\n"
                }
            } catch {
                report += "REFUSED: \(error)\n"
            }
            report += "\n"
        }
        try report.write(toFile: outDir + "/repro-report.txt", atomically: true, encoding: .utf8)
        try jsonLines.write(toFile: outDir + "/repro.jsonl", atomically: true, encoding: .utf8)
    }

    // MARK: 2. Realistic templates must compile.

    @Test("realistic templates compile")
    func realistic() throws {
        let sources = [
            """
            @template(items: [Item], active: Bool, label: String)
            <ul class="list @if active { active }">
            @for item in items {
              <li id={ item.id } class="row { item.kind }" data-x='{ item.x }'><a href={ item.path }>{ item.title }</a></li>
            }
            </ul>
            <input type="checkbox" @if active { checked } />
            <div class=@if active { "on" } @else { "off" }>{ label }</div>
            <p class=@if active { { label } } @else { "off" }>x</p>
            """,
            "@for i in xs { @for j in ys { <li>{ j }</li> } }<p>{ y }</p>",
            "@if c { @for i in xs { <li>{ i }</li> } }<p>{ y }</p>",
            "@for i in xs { @if c { <b>{ i }</b> } }<p>{ y }</p>",
            "@for i in xs { @if c { <b> } }<p>{ y }</p>",
            "<tr>@for c in cols { <td class=@if c.x { \"a\" } @else { \"b\" }>{ c }</td> }</tr>",
            "<div class=\"@for c in cs { { c } }\">x</div>",
            "<script>@for i in xs { console.log({ i }); }</script>",
            "<table>@for r in rows { <tr>@for c in r { <td title={ c.t }>{ c }</td> }</tr> }</table>{ z }",
            "@while more { <li>{ x }</li> }<a href={ z }>",
            "<select>@for o in opts { <option value={ o.v } @if o.sel { selected }>{ o.n }</option> }</select>",
        ]
        var report = ""
        for src in sources {
            do {
                _ = try compile(src)
                report += "OK: \(src.prefix(80).replacingOccurrences(of: "\n", with: "⏎"))\n"
            } catch {
                report += "REFUSED: \(src.prefix(80).replacingOccurrences(of: "\n", with: "⏎"))\n   \(error)\n"
            }
        }
        // Expected refusals / poison behaviour
        let expectRefused = [
            "@for i in xs { @if c { <a href= } }<p>{ y }</p>",
            "@for i in xs { @if c { <a href=\" } @else { <a href=\" } }\"<p>{ y }</p>",
            "@for i in xs { <a x=\" }\"<b href={ z }>",
            "@for i in xs { <!-- }@for j in ys { <p>{ j }</p> }",
            "@if c { @for i in xs { <!-- } }<p>{ y }</p>",
            "@for i in xs { @for j in ys { <!-- } }<p>{ y }</p>",
            "@for i in xs { @for j in ys { <p> } <!-- }<p>{ y }</p>",
        ]
        for src in expectRefused {
            do {
                let swift = try compile(src)
                report += "UNEXPECTEDLY COMPILED: \(src)\n\(swift)\n"
            } catch {
                report += "refused as expected: \(src)\n   \(error)\n"
            }
        }
        try report.write(toFile: outDir + "/realistic-report.txt", atomically: true, encoding: .utf8)
    }

    // MARK: 3. Differential fuzz.

    @Test("fuzz")
    func fuzz() throws {
        let fragments: [String] = [
            "<a href=", "<b class=", "\"", "'", ">", " ", "x", "<!--", "-->", "<script>", "</script>",
            "<p>", "</p>", "{ y }", "{ y }", "{ y }", "=", "<", "</", "<!", "-", "!>", "/", "<!-->",
            "--!>", "<!--->", "<style>", "</style>", "\n", "<h", "1",
        ]
        var rng = SplitMix(state: 0xC0FFEE)
        func gen(depth: Int, rng: inout SplitMix) -> String {
            let n = 2 + Int(rng.next() % 5)
            var s = ""
            for _ in 0..<n {
                let roll = rng.next() % 100
                if depth < 2 && roll < 30 {
                    let kind = rng.next() % 4
                    let inner = gen(depth: depth + 1, rng: &rng)
                    switch kind {
                    case 0: s += "@if c { \(inner) }"
                    case 1: s += "@if c { \(inner) } @else { \(gen(depth: depth + 1, rng: &rng)) }"
                    case 2: s += "@for i in xs { \(inner) }"
                    default: s += "@while c { \(inner) }"
                    }
                } else {
                    s += fragments[Int(rng.next() % UInt64(fragments.count))]
                }
            }
            return s
        }
        let total = 40_000
        var compiled = 0
        var refused: [String: Int] = [:]
        var lexOrParse = 0
        var executions = 0
        var scannerHits: [String] = []
        var jsonLines = ""
        var jsonCount = 0
        for _ in 0..<total {
            let src = gen(depth: 0, rng: &rng)
            guard src.contains("{ y }") else { continue }
            let swift: String
            do {
                swift = try compile(src)
            } catch let error as CodegenError {
                let key: String
                switch error {
                case .interpolationInsideTag: key = "insideTag"
                case .partialUnquotedAttributeValue: key = "partial"
                case .interpolationInAmbiguousContext: key = "ambiguous"
                case .interpolationAsElementName: key = "elementName"
                default: key = "other"
                }
                refused[key, default: 0] += 1
                continue
            } catch {
                lexOrParse += 1
                continue
            }
            compiled += 1
            let nodes = parseEmitted(swift)
            for _ in 0..<3 {
                var out = ""
                var hits: [Hit] = []
                execute(nodes, payload: { _ in "zz onxx=1" }, rng: &rng, out: &out, hits: &hits)
                executions += 1
                for hit in hits where !isSafe(hit.state) {
                    scannerHits.append("\(hit.state) :: \(src) :: \(hit.prefix.debugDescription)")
                }
                if jsonCount < 60_000 && !hits.isEmpty {
                    let obj: [String: String] = ["src": src, "html": out]
                    let data = try JSONSerialization.data(withJSONObject: obj)
                    jsonLines += String(decoding: data, as: UTF8.self) + "\n"
                    jsonCount += 1
                }
            }
        }
        var report = "total=\(total) compiled=\(compiled) lexOrParse=\(lexOrParse) refused=\(refused) executions=\(executions) jsonLines=\(jsonCount)\n"
        report += "scanner-oracle hits: \(scannerHits.count)\n"
        for h in scannerHits.prefix(50) { report += "  \(h)\n" }
        try report.write(toFile: outDir + "/fuzz-report.txt", atomically: true, encoding: .utf8)
        try jsonLines.write(toFile: outDir + "/fuzz.jsonl", atomically: true, encoding: .utf8)
    }
}
