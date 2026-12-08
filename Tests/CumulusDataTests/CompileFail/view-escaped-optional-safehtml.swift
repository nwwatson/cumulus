// Compile-fail fixture for CompileFailTests (#274, ADR 0038): the optional
// twin of `view-escaped-safehtml.swift`. A `SafeHTML?` in `<title>` or
// `<textarea>` content or an attribute value picks the unavailable
// `escaped(_: SafeHTML?)` overload, whose message names `?.value` — it does
// not fall back to the generic optional overload, because `SafeHTML` is
// deliberately not `CustomStringConvertible`. The line marked
// `COMPILE-FAIL` is the one error; the test also typechecks this file with
// that line removed, which must succeed warning-free.
// Excluded from the CumulusDataTests target in Package.swift.
//
// A CumulusView fixture living under CumulusDataTests, as the `routes-`
// fixtures are: the harness's fixture directory is hard-coded here.
import CumulusView

struct Probe: Template {
    let html: SafeHTML?

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<textarea name=\"body\">")
        buffer.escaped(html)  // COMPILE-FAIL
        buffer.escaped(html?.value)
        buffer.raw("</textarea>")
        buffer.text(html)
    }
}
