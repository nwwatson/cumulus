// Compile-fail fixture for CompileFailTests (#173, ADR 0012 "SafeHTML does
// not reach XML or text raw"): `XMLBuffer` has no `SafeHTML` overload and
// `SafeHTML` is not `CustomStringConvertible`, so `{ post.bodyHTML }` in a
// `.rss` template — which compiles to `buffer.text(post.bodyHTML)` — must
// not compile. The line marked `COMPILE-FAIL` is the one error; the test
// also typechecks this file with that line removed, which must succeed
// warning-free — and what remains is the spelling the ADR prescribes,
// `.value`, which escapes. Excluded from the CumulusDataTests target in
// Package.swift.
//
// A CumulusView fixture living under CumulusDataTests, as the `routes-`
// fixtures are: the harness's fixture directory is hard-coded here.
import CumulusView

struct Probe: XMLTemplate {
    static let mediaType: XMLMediaType = .rss

    let bodyHTML: SafeHTML

    func render(into buffer: inout XMLBuffer, context: RenderContext) {
        buffer.raw("<content:encoded>")
        buffer.text(bodyHTML)  // COMPILE-FAIL
        buffer.text(bodyHTML.value)
        buffer.raw("</content:encoded>")
    }
}
