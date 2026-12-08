// Compile-fail fixture for CompileFailTests (#274, ADR 0038): in `<title>`
// and `<textarea>` content and in attribute values codegen emits
// `buffer.escaped(…)`, whose `SafeHTML` overload is
// `@available(*, unavailable)` with a message naming `.value`. The line
// marked `COMPILE-FAIL` is the one error; the test also typechecks this file
// with that line removed, which must succeed warning-free — so the accepted
// spellings below resolve to available overloads with no ambiguity.
// Excluded from the CumulusDataTests target in Package.swift.
//
// A CumulusView fixture living under CumulusDataTests, as the `routes-`
// fixtures are: the harness's fixture directory is hard-coded here.
import CumulusView

struct Probe: Template {
    let html: SafeHTML
    let title: String
    let subtitle: String?
    let count: Int
    let css: SafeCSS

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<textarea name=\"body\">")
        buffer.escaped(html)  // COMPILE-FAIL
        buffer.escaped(html.value)
        buffer.escaped(title)
        buffer.escaped(subtitle)
        buffer.escaped(count)
        buffer.escaped(css)
        buffer.raw("</textarea>")
        buffer.text(html)
    }
}
