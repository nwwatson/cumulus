# 0005 — Where `{ expr }` is refused

**Status:** accepted · 2026-09-16 · extends 0002 (does not supersede it)

ADR 0002 locks `{ expr }` as "HTML escaping always on" and is silent on
where it may appear. The template compiler refuses it wherever escaping
alone cannot make the output safe, because an escaped value can still
combine with the literal text written after it to complete a closer the
escaper never sees. The refused positions: inside an HTML comment, a
`<!DOCTYPE>`, a `<![CDATA[ … ]]>` section or the `<!` that opens one
(`CodegenError.interpolationInComment` — move the interpolation outside or
delete it); inside `<script>`, in HTML or inline SVG, and anywhere after a
`<script>` whose content contains `<!--` (`interpolationInScript` — keep
the script static and put the value on a `data-` attribute the script
reads, `<html data-theme-mode={ mode }>` or a Stimulus `data-*-value`,
which is how Prose's `var mode = '<%= theme_mode %>'` ports); inside
`<style>`, `<title>`, `<textarea>` and the other elements a browser reads
as text in HTML but as markup inside inline SVG or MathML, wherever the two
readings place the interpolation differently (`interpolationInTextElement`
— quote the value, `name="{ expr }"`, or move it outside the element), and
while such an element's end tag is partly written, `</tit{ x }le>`
(`interpolationAsElementName`); and, as before, as an element name or
inside a tag anywhere but as a whole attribute value. Decided in issue #5
(PR #40), review passes 3–4.
