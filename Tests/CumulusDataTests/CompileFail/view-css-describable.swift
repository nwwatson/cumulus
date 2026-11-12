// Compile-fail fixture for CompileFailTests (#165, ADR 0021): inside
// `<style>` codegen emits `buffer.css(…)`, and `css` takes only `SafeCSS`
// and numbers — any other `CustomStringConvertible` (here a `Bool`) picks
// an `@available(*, unavailable)` overload whose message names
// `SafeCSS(trusted:)` and the `style="…"` alternative. The
// line marked `COMPILE-FAIL` is the one error; the test also typechecks this
// file with that line removed, which must succeed warning-free — so the
// accepted spellings below resolve to available overloads with no ambiguity.
// Excluded from the CumulusDataTests target in Package.swift.
//
// A CumulusView fixture living under CumulusDataTests, as the `routes-`
// fixtures are: the harness's fixture directory is hard-coded here.
import CumulusView

struct Probe: Template {
    let name: Bool
    let font: SafeCSS
    let accent: SafeCSS?
    let weight: Int
    let size: Double

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<style>:root { --font-display: ")
        buffer.css(name)  // COMPILE-FAIL
        buffer.css(font)
        buffer.css(accent)
        buffer.css(weight)
        buffer.css(size)
        buffer.raw("; }</style>")
    }
}
