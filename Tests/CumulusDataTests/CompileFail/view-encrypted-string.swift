// Compile-fail fixture for CompileFailTests (#442, ADR 0073 decision 5): an
// `EncryptedString` is deliberately not `CustomStringConvertible`, so a
// template's `{ webhook.signingSecret }` — codegen's `buffer.text(…)` — has
// no overload and does not compile. The line marked `COMPILE-FAIL` is the one
// error; the test also typechecks this file with that line removed, which
// must succeed warning-free — so a plain `String` field beside it still
// renders.
// Excluded from the CumulusDataTests target in Package.swift.
//
// A CumulusView fixture living under CumulusDataTests, as the `view-`
// fixtures are: the harness's fixture directory is hard-coded here.
import CumulusData
import CumulusView

struct Probe: Template {
    let secret: EncryptedString
    let url: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<p>")
        buffer.text(secret)  // COMPILE-FAIL
        buffer.text(url)
        buffer.raw("</p>")
    }
}
