import Foundation
import Testing

@testable import CumulusTemplates

// Review-time oracle probes for the markup scanner (#5). Not part of the
// package: copy this file to `Tests/CumulusTemplatesTests/ZZOracleProbes.swift`
// for one `swift test --filter ZZOracleProbes` run and delete the copy
// afterwards. See README.md in this directory.
//
// Amendment 4 of docs/plans/issue-5.md extended the pass-3 harness in three
// ways: the payload alphabet now includes `-`, `--`, `!`, `]`, `]]` and
// closer fragments (`ipt`, `le`, `/`) so an escaped runtime string can
// *complete* a closer together with the literal text after it; the
// reproduction list carries the pass-4 rows; and the fuzz generator wraps
// interpolations inside comments, `<script>`, `<style>`, `<title>`,
// `<textarea>` and CDATA on purpose.

private let outDir: String = {
    guard let dir = ProcessInfo.processInfo.environment["CUMULUS_ORACLE_OUT"] else {
        fatalError("set CUMULUS_ORACLE_OUT to the directory the reports and .jsonl files go to")
    }
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}()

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

/// `HTMLBuffer.escape`, re-spelled here so the harness never links CumulusView.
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
    let state: MarkupContext.Verdict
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

/// Every payload either carries the injection marker (`zz onxx=1`) or is a
/// closer fragment that the *literal text after the interpolation* may
/// complete: `--` + `>`, `-` + `->`, `!` after `--`, `]`/`]]` + `>`, `ipt`
/// after `</scr`, `le` after `</sty`/`</tit`, `/` after `<`. Pass 3 used
/// only `zz onxx=1`, which contains none of those characters, so it could not
/// reach the comment/CDATA/closer holes.
private let fuzzPayloads: [String] = [
    "zz onxx=1", "zz onxx=1", "zz onxx=1",
    "zz onxx=1--", "zz onxx=1-", "--zz onxx=1", "-zz onxx=1",
    "zz onxx=1--!", "]]zz onxx=1", "zz onxx=1]]", "zz onxx=1]",
    "--", "-", "!", "--!", "]", "]]", "]]]", "/", "ipt", "le", "ript", "tle",
]

private func execute(
    _ nodes: [Node],
    payload: (String, inout SplitMix) -> String,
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
            hits.append(Hit(prefix: out, expr: expr, state: ctx.verdict))
            out += escape(payload(expr, &rng))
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

/// The scanner-as-oracle half: a fresh scan of the concrete output at the
/// moment an interpolation is emitted. `.plain` and `.quoted` are the only
/// safe verdicts — `.comment` is not a safe position under Amendment 4.
private func isSafe(_ verdict: MarkupContext.Verdict) -> Bool {
    switch verdict {
    case .plain, .quoted: return true
    default: return false
    }
}

private func refusalKey(_ error: CodegenError) -> String {
    switch error {
    case .interpolationInsideTag: return "insideTag"
    case .partialUnquotedAttributeValue: return "partial"
    case .interpolationInAmbiguousContext: return "ambiguous"
    case .interpolationAsElementName: return "elementName"
    case .interpolationInComment: return "comment"
    case .interpolationInScript: return "script"
    case .interpolationInTextElement: return "textElement"
    default: return "other:\(String(describing: error).prefix(40))"
    }
}

@Suite("ZZ oracle probes", .serialized)
struct ZZOracleProbes {
    // MARK: 1. Reproductions through the full pipeline, rendered with hostile values.

    /// Each case is rendered once per `x` value below; `z` always carries the
    /// marker and `y` a second marker. The html5lib half decides.
    static let xValues = ["", "--", "-", "!", "--!", "]", "]]", "]]]", "foo", "DOCTYPE", "le", "ipt", "/"]

    @Test("reproductions")
    func reproductions() throws {
        let cases: [(String, String)] = [
            // ---- pass 3 (Amendment 3) rows ----
            ("decl-open-then-dashes", "<!{ x }--> <a href={ z }>"),
            ("decl-open-then-gt-then-quoted-closer", "<!{ x } > <a title=\"--> <b href={ z }>\""),
            ("comment-start-dash", "<!-{ x }-> <a href={ z }>"),
            ("abrupt-empty-comment", "<!--> <a href={ z }>"),
            ("abrupt-empty-comment-dash", "<!---> <a href={ z }>"),
            ("bang-close", "<!-- x --!> <a href={ z }>"),
            ("eq-after-space", "<a ={ z }>"),
            ("eq-after-tagname", "<a={ z }>"),
            ("eq-after-slash", "<a/={ z }>"),
            ("eq-after-quoted-value", "<a x=\"y\"={ z }>"),
            ("elem-open", "<{ tag }>"),
            ("elem-close", "</{ tag }>"),
            ("elem-partial", "<h{ level }>"),
            ("elem-h1", "<h1{ x }>"),
            ("lt-in-script", "<script>if (a <{ x }) {}</script>"),
            ("lt-in-comment", "<!-- <{ x } -->"),
            ("lt-space", "a < { x }"),
            ("question", "<?{ x }> <a href={ z }>"),
            ("closing-space", "</ { x }> <a href={ z }>"),
            ("decl-open-only", "<!{ x }> <a href={ z }>"),
            ("cdata", "<svg><![CDATA[ a > <a href={ z }> ]]></svg>"),
            ("scripts-not-closer", "<script>x</scripts><a href={ z }>{ y }</script>"),
            ("textarea", "<textarea><a href={ z }></textarea>"),
            ("style-upper", "<style>a</STYLE><a href={ z }>"),
            // ---- repro-b (pass 3, run separately then) ----
            ("closing-space-script", "</ <script><a href={ z }></script>"),
            ("closing-lt-script", "</<script><a href={ z }></script>"),
            ("closing-digit-comment", "</1<!-- > <a href={ z }>"),
            ("question-script", "<? <script><a href={ z }></script>"),
            ("question-comment", "<?<!-- > <a href={ z }>"),
            ("decl-x-script", "<!x <script><a href={ z }></script>"),
            // ---- Amendment 3 rows 5–9 ----
            ("svg-script", "<svg><script><b href={ z }></script></svg>"),
            ("svg-style", "<svg><style><b href={ z }></style></svg>"),
            ("textarea-quote", "<textarea><a x=\" </textarea><b href={ z }> \">"),
            ("title-quote", "<title><a x=\" </title><b href={ z }> \">"),
            ("script-double-escaped", "<script><!--<script></script><a x=\"</script><b href={ z }>"),
            ("cdata-comment", "<svg><![CDATA[ > <!-- ]]> <b href={ z }>"),
            ("scripts-then-comment", "<script>x</scripts><!-- </script><b href={ z }>-->"),
            ("scripts-then-quote", "<script>x</scripts><a href=\"</script><b href={ z }>\">"),
            // ---- pass 4 rows: the payload completes a closer with the literal after it ----
            ("p4-1-comment-payload-dashes", "<!-- { x }> <a href={ z }>"),
            ("p4-2-comment-payload-dash", "<!-- a -{ x }> <a href={ z }>"),
            ("p4-3-comment-payload-bang", "<!-- a --{ x }-> <a title=\"--> <b href={ z }>\">"),
            ("p4-4-script-comment-payload", "<script><!-- { x }> <script></script><a href={ z }>"),
            ("p4-5-cdata-payload-bracket", "<svg><![CDATA[ ]{ x }> <a href={ z }>"),
            ("p4-6-title-mid-closer", "<title>x</tit{ x }><a href={ z }>"),
            ("p4-7-style-mid-closer", "<style>x</sty{ x }><a href={ z }>"),
            ("p4-8-script-mid-closer", "<script>x</scr{ x }><a href={ z }>"),
            ("p4-9-style-lt-then-payload-slash", "<style>x<{ x }style><a href={ z }>"),
            ("p4-10-abrupt-comment-lures-quote", "<!--> <a x=\"--> <b href={ z }>\">"),
            ("p4-11-double-escaped-lures-quote", "<script><!--<script></script> <a x=\"--> </script><b href={ z }>\">"),
            ("p4-12-old-style-script-comment", "<script><!-- x --> </script><a href={ z }>"),
            ("p4-13-doctype-payload", "<!DOCTYPE { x }> <a href={ z }>"),
            ("p4-14-comment-plain", "<!-- { x } --> <a href={ z }>"),
            ("p4-15-script-plain", "<script>var m = '{ x }';</script><a href={ z }>"),
            ("p4-16-cdata-plain", "<svg><![CDATA[ { x } ]]></svg><a href={ z }>"),
            ("p4-17-style-plain", "<style>.a \\{ color: { x } \\}</style><a href={ z }>"),
            ("p4-18-title-plain", "<title>{ x }</title><a href={ z }>"),
            ("p4-19-textarea-plain", "<textarea name=\"body\">{ x }</textarea><a href={ z }>"),
            ("p4-20-svg-title-rejoins", "<svg><title>x</title></svg><a href={ z }>"),
            ("p4-21-cdata-triple-bracket", "<svg><![CDATA[ x ]]]></svg><a href={ z }>"),
            ("p4-22-script-appropriate-end-tag-space", "<script>x</script ><a href={ z }>"),
            ("p4-23-prose-theme-rewrite", "<html data-theme-mode={ x }><script>var m = document.documentElement.dataset.themeMode;</script><title>{ y }</title><a href={ z }></html>"),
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
                for xValue in Self.xValues {
                    var rng = SplitMix(state: 1)
                    var out = ""
                    var hits: [Hit] = []
                    execute(
                        nodes,
                        payload: { expr, _ in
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
            "<table>@for r in rows { <tr>@for c in r { <td title={ c.t }>{ c }</td> }</tr> }</table>{ z }",
            "@while more { <li>{ x }</li> }<a href={ z }>",
            "<select>@for o in opts { <option value={ o.v } @if o.sel { selected }>{ o.n }</option> }</select>",
            // Amendment 3/4 additions — the shapes a Prose port writes.
            "<!DOCTYPE html><html data-theme-mode={ mode }><head><script>var m = document.documentElement.dataset.themeMode;</script><title>{ title }</title><meta name=\"application-name\" content=\"{ siteName }\"></head></html>",
            "<title>{ title }</title>",
            "<textarea name=\"body\" rows=\"3\">{ body }</textarea>",
            "<noscript><img src=\"{ pixel }\"></noscript>",
            "<svg><title>Icon</title><path d=\"M0\"/></svg><a href={ z }>",
            "@for s in scripts { <script src={ s }></script> }<p>{ y }</p>",
            "<script src=\"/app.js\" data-comment-edit-comment-id-value={ id }></script><a href={ z }>",
            "<div data-controller=\"traffic-chart\" data-traffic-chart-data-value=\"{ json }\"></div>",
            "<style>.a \\{ color: { c } \\}</style><a href={ z }>",
            "<!-- a static comment --><a href={ z }>",
            "<!--><a href={ z }>",
            // A static script with a `<` in it: the data path reads `<b) \\{ x = 1 \\}</script>`
            // as a tag and rejoins the script path at `</script>`; literal braces
            // inside a script are `\\{ \\}` (ADR 0002), never an interpolation.
            "<script>if (a<b) \\{ x = 1 \\}</script><a href={ z }>",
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
        // Expected refusals / poison behaviour. Amendment 4 moves the
        // `<script>@for … console.log({ i }) …` shape and Prose's
        // `var mode = '{ theme }'` here: no interpolation inside <script>.
        let expectRefused = [
            "@for i in xs { @if c { <a href= } }<p>{ y }</p>",
            "@for i in xs { @if c { <a href=\" } @else { <a href=\" } }\"<p>{ y }</p>",
            "@for i in xs { <a x=\" }\"<b href={ z }>",
            "@for i in xs { <!-- }@for j in ys { <p>{ j }</p> }",
            "@if c { @for i in xs { <!-- } }<p>{ y }</p>",
            "@for i in xs { @for j in ys { <!-- } }<p>{ y }</p>",
            "@for i in xs { @for j in ys { <p> } <!-- }<p>{ y }</p>",
            "<script>@for i in xs { console.log({ i }); }</script>",
            "<script>var mode = '{ theme }';</script>",
            "<!-- { x } -->",
            "<svg><![CDATA[ { x } ]]></svg>",
            "<script><!-- x --></script><a href={ z }>",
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
            // Amendment 3/4 fragments: the regions pass 3 could not reach.
            "<svg>", "</svg>", "<title>", "</title>", "<textarea>", "</textarea>", "<noscript>",
            "</noscript>", "<![CDATA[", "]]>", "]", "<?", "</scripts>", "<script><!--", "</scr", "ipt>",
            "</sty", "le>", "</tit", "<script", "--", "]]",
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
                } else if depth < 2 && roll < 45 {
                    // Amendment 4: place interpolations *inside* a region on
                    // purpose, so the refusal (or the hole) is exercised.
                    let inner = gen(depth: depth + 1, rng: &rng)
                    switch rng.next() % 7 {
                    case 0: s += "<!-- \(inner) -->"
                    case 1: s += "<!--\(inner)>"
                    case 2: s += "<script>\(inner)</script>"
                    case 3: s += "<svg><![CDATA[ \(inner) ]]></svg>"
                    case 4: s += "<style>\(inner)</style>"
                    case 5: s += "<title>\(inner)</title>"
                    default: s += "<textarea>\(inner)</textarea>"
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
                refused[refusalKey(error), default: 0] += 1
                continue
            } catch {
                lexOrParse += 1
                continue
            }
            compiled += 1
            let nodes = parseEmitted(swift)
            for _ in 0..<4 {
                var out = ""
                var hits: [Hit] = []
                execute(
                    nodes,
                    payload: { _, rng in fuzzPayloads[Int(rng.next() % UInt64(fuzzPayloads.count))] },
                    rng: &rng, out: &out, hits: &hits)
                executions += 1
                for hit in hits where !isSafe(hit.state) {
                    scannerHits.append("\(hit.state) :: \(src) :: \(hit.prefix.debugDescription)")
                }
                if jsonCount < 80_000 && !hits.isEmpty {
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
