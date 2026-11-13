# 0022 — `XMLBuffer.text` replaces characters XML forbids with U+FFFD

**Status:** accepted · 2026-11-12 · extends 0012 "Decided edges" (does not supersede it)

ADR 0012 says `XMLBuffer.text` "uses `HTMLBuffer`'s five-character escaper … so everything that escaper produces is well-formed XML". That was false for input: the escaper copies a C0 control character XML 1.0 forbids straight into the document, and the whole document then fails to parse. One post title holding a vertical tab makes `/feed` unreadable to a reader.

**Decision.** `XMLBuffer.text` (all three overloads, through one private helper) replaces each of these 31 code points with U+FFFD REPLACEMENT CHARACTER (UTF-8 `EF BF BD`):

- U+0000–U+0008, U+000B, U+000C, U+000E–U+001F (29 C0 controls)
- U+FFFE and U+FFFF

Tab, LF, CR and everything else pass through. The five-entity escaping is unchanged. The replacement happens in the one shared byte scanner in `HTMLBuffer.swift`, which gained an explicit `replacingXMLForbidden` parameter; HTML call sites pass `false` and `HTMLBuffer` output is byte-identical. There is still one escaper.

**Matches Builder.** Rails' `Builder::XChar.encode` does the same. Measured on builder 3.3.0 / Ruby 3.4.4 (the versions `prose-rails` locks), for every scalar U+0000–U+10FFFF:

```sh
cd ~/Projects/full-stack-vapor/prose-rails && bundle exec ruby -e 'require "builder"; puts "ruby #{RUBY_VERSION} builder #{Gem.loaded_specs["builder"].version} replacement U+%04X" % Builder::XChar::REPLACEMENT_CHAR.ord; d = Hash.new { |h, k| h[k] = [] }; ((0..0xD7FF).to_a + (0xE000..0x10FFFF).to_a).each { |cp| next if [38, 60, 62].include?(cp); o = Builder::XmlMarkup.new.t([cp].pack("U"))[3..-5]; d[o.unpack("U*").map { |c| "U+%04X" % c }.join(" ")] << cp unless o == [cp].pack("U") }; d.each { |o, cps| puts "#{o} <- " + cps.map { |c| "%04X" % c }.join(" ") }; pin = Builder::XmlMarkup.new.title("ctl\u000Bx\u0000y\u001Fz"); puts pin.unpack("U*").map { |c| c < 0x80 ? c.chr : "\\u{%04X}" % c }.join'
```

Output (first line, the U+FFFD row, and the last line; the 27 rows between map U+0080–U+009F to Windows-1252 characters):

```
ruby 3.4.4 builder 3.3.0 replacement U+FFFD
U+FFFD <- 0000 0001 0002 0003 0004 0005 0006 0007 0008 000B 000C 000E 000F 0010 0011 0012 0013 0014 0015 0016 0017 0018 0019 001A 001B 001C 001D 001E 001F FFFE FFFF
…
<title>ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z</title>
```

Builder's substitute is U+FFFD (`'*'` is only its fallback for Ruby 1.8 without UTF-8), and it replaces U+FFFE and U+FFFF rather than dropping them. Both are outside XML 1.0's `Char` production and parsers reject them raw.

**Divergences, deliberate.**

- Builder also transliterates 27 C1 controls (U+0080–U+009F) to Windows-1252 characters. Those are legal XML 1.0, it is not a well-formedness matter, and no Prose need pulls it. Not copied; U+0080, U+0085, U+009F are pinned as unchanged.
- Builder escapes only `& < >` in element text; Cumulus escapes `& < > " '` everywhere. Parse-equivalent in element text, so byte equality with Builder holds only for quote-free input.

**Scope fence.** `raw(StaticString)` stays verbatim (an author's literal). `TextBuffer` and `HTMLBuffer` are unchanged. No Builder-style `&#10;`/`&#13;` in attribute values. No validation of names. U+007F, other noncharacters and C1 controls are legal XML and pass through.

**Pinned by** (`Tests/CumulusViewTests`): `XMLBuffer` suite — `forbiddenControlsBecomeReplacementCharacter`, `controlBoundaries`, `nonCharactersFFFEAndFFFFAreReplaced`, `otherScalarsPassThrough`, `allThreeOverloadsSubstitute`, `mixedWithEscapablesAndMultiByteNeighbours`, `bridgedStringSubstitutes`, `matchesBuilderForTheIssuePin`, `htmlBufferIsUnchanged`, `rawStaysVerbatim`, `substitutedDocumentsAreWellFormed`, `rawForbiddenElementTextDoesNotParse`; and `Compiled goldens render: XML and text` — `feedSubstitutesForbiddenCharacters` (the compiled `XmlFeed`, parsed with `XMLParser`).

Nothing else in 0012 changes.
