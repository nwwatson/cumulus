# WHATWG named character references

`entities.json` is the table from the HTML Standard, section 13.5 ("Named
character references"). It is vendored so that `NamedEntityTableTests` can
check the generated `Sources/CumulusView/Sanitizer/HTMLNamedEntities.swift`
without the network.

- URL: `https://html.spec.whatwg.org/entities.json`
- Retrieved: 2026-12-04
- Size: 145,897 bytes
- sha256: `d741d877ac77c4194c4ad526b5b4a19aef8dfe411ab840a466891cdbb9f362e6`
- Entries: 2,231 (106 without a trailing `;`)
- Licence: the HTML Standard is published under CC BY 4.0
  ("Copyright © WHATWG (Apple, Google, Mozilla, Microsoft). This work is
  licensed under a Creative Commons Attribution 4.0 International
  License", https://html.spec.whatwg.org/multipage/acknowledgements.html).

To regenerate the Swift table: `tools/sanitizer/generate-entities`.
