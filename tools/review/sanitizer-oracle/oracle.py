"""Browser-side oracle for HTMLSanitizer (#16, ADR 0031).

Parses every sanitizer output with html5lib (a spec-compliant HTML5 parser)
as a fragment inside <div>, the way a page embeds a post body, and reports
anything a browser would build that the allowlist does not permit: an
element, an element in a foreign (SVG/MathML) namespace, an attribute, a
comment, a URL whose scheme is not allowed, or an iframe src that is not the
YouTube embed. The allowlist is written out again here on purpose, so the
check does not share code with the Swift under test.

Usage: oracle.py sanitizer.jsonl   (lines of {"input": ..., "output": ...})
The last line printed is the result.
"""
import json
import re
import sys

import html5lib

KEPT = {
    "a", "abbr", "acronym", "address", "b", "big", "blockquote", "br", "cite", "code", "dd", "del",
    "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr",
    "i", "img", "ins", "kbd", "li", "mark", "ol", "p", "pre", "samp", "small", "span", "strong", "sub",
    "sup", "time", "tt", "ul", "var", "iframe",
}
GLOBAL = {"class", "title", "lang"}
PER_ELEMENT = {
    "a": {"href"},
    "img": {"src", "alt", "width", "height", "loading"},
    "blockquote": {"cite"},
    "del": {"cite", "datetime"},
    "ins": {"cite", "datetime"},
    "time": {"datetime"},
    "h2": {"id"},
    "h3": {"id"},
    "h4": {"id"},
    "iframe": {"src", "width", "height", "frameborder", "allowfullscreen", "loading", "allow"},
}
LINK_SCHEMES = {"http", "https", "mailto", "tel"}
IMAGE_SCHEMES = {"http", "https"}
EMBED = re.compile(r"\Ahttps://www\.youtube\.com/embed/[A-Za-z0-9_-]{1,64}\Z")
HEADING_ID = re.compile(r"\A[a-z0-9]+(-[a-z0-9]+)*\Z")
# The URL Standard: strip leading/trailing C0 controls and space, remove
# tab/LF/CR, then a scheme is ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":".
SCHEME = re.compile(r"\A([A-Za-z][A-Za-z0-9+.\-]*):")


def scheme_of(value):
    value = value.strip("".join(chr(c) for c in range(0x21)))
    value = value.replace("\t", "").replace("\n", "").replace("\r", "")
    match = SCHEME.match(value)
    return match.group(1).lower() if match else None


def check(node, hits):
    for child in node:
        tag = child.tag
        if not isinstance(tag, str):
            hits.append("comment")
            continue
        if tag.startswith("{"):
            hits.append(f"foreign element {tag}")
            check(child, hits)
            continue
        if tag not in KEPT:
            hits.append(f"element <{tag}>")
        allowed = GLOBAL | PER_ELEMENT.get(tag, set())
        for name, value in child.attrib.items():
            if name not in allowed:
                hits.append(f"attribute {name} on <{tag}>")
                continue
            if tag == "iframe" and name == "src":
                if not EMBED.match(value):
                    hits.append(f"iframe src {value!r}")
            elif name in ("href", "cite") or (tag == "img" and name == "src"):
                schemes = IMAGE_SCHEMES if tag == "img" else LINK_SCHEMES
                scheme = scheme_of(value)
                if scheme is not None and scheme not in schemes:
                    hits.append(f"{name} scheme {scheme!r} on <{tag}>")
            elif name == "id" and not HEADING_ID.match(value):
                hits.append(f"id {value!r} on <{tag}>")
        if tag == "iframe" and "src" not in child.attrib:
            hits.append("iframe without src")
        check(child, hits)


def main(path):
    parsed = 0
    flagged = 0
    for line in open(path, encoding="utf-8"):
        parsed += 1
        record = json.loads(line)
        fragment = html5lib.parseFragment(
            record["output"], container="div", namespaceHTMLElements=False
        )
        hits = []
        check(fragment, hits)
        if hits:
            flagged += 1
            if flagged <= 20:
                print("HIT", json.dumps(record)[:400], "->", hits[:3])
    print(f"parsed={parsed} outputs-with-findings={flagged}")


if __name__ == "__main__":
    main(sys.argv[1])
