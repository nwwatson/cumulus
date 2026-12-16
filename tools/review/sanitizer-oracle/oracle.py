"""Browser-side oracle for HTMLSanitizer (#16, #409, ADRs 0031 and 0065).

Parses every sanitizer output with html5lib (a spec-compliant HTML5 parser)
as a fragment inside <div>, the way a page embeds a post body, and reports
anything a browser would build that the allowlist does not permit: an
element, an element in a foreign (SVG/MathML) namespace, an attribute, a
comment, a URL whose scheme is not allowed, or an iframe src that is not the
YouTube embed. The allowlist is written out again here on purpose, so the
check does not share code with the Swift under test.

The rich-text grammar includes ADR 0075's tables (table thead tbody tfoot tr
th td caption, colspan/rowspan of 1-4 digits at most 1000 on th and td).

With --preset comment the grammar is HTMLSanitizer.comment's (ADR 0065): 15
elements, href on a, title on any kept element, and every a must carry
rel="nofollow noopener" target="_blank" exactly.

With --preset attachments the grammar is the rich-text one plus ADR 0075's
<action-text-attachment>, for SanitizerFixtures.post (kinds blob,
remote_image, x_post, youtube_video): the element must be empty, carry only
sgid content-type url caption alt filename filesize width height
presentation, a valid content-type (type/subtype from [a-z0-9.+-], at most
127 bytes, or exactly image/*), and either a sgid of a listed kind other than
remote_image with a 1-64 byte [A-Za-z0-9_-] id and no url, or no sgid and a
non-empty url with an image scheme.

Usage: oracle.py [--preset rich-text|comment|attachments] sanitizer.jsonl
(lines of {"input": ..., "output": ...}). The last line printed is the result.
"""
import argparse
import json
import re

import html5lib

KEPT = {
    "a", "abbr", "acronym", "address", "b", "big", "blockquote", "br", "cite", "code", "dd", "del",
    "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr",
    "i", "img", "ins", "kbd", "li", "mark", "ol", "p", "pre", "samp", "small", "span", "strong", "sub",
    "sup", "time", "tt", "ul", "var", "iframe",
    # ADR 0075 decision 8
    "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption",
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
    "th": {"colspan", "rowspan"},
    "td": {"colspan", "rowspan"},
}
SPAN = re.compile(r"\A[0-9]{1,4}\Z")

# ADR 0075 decision 2 (--preset attachments), typed out separately.
ATTACHMENT = "action-text-attachment"
ATTACHMENT_ATTRIBUTES = {
    "sgid", "content-type", "url", "caption", "alt", "filename", "filesize", "width", "height", "presentation",
}
ATTACHMENT_KINDS = {"blob", "remote_image", "x_post", "youtube_video"}
CONTENT_TYPE = re.compile(r"\A[a-z0-9.+\-]+/[a-z0-9.+\-]+\Z")
REFERENCE = re.compile(r"\A([a-z][a-z0-9_]{0,31}):([A-Za-z0-9_\-]{1,64})\Z")
DIGITS = re.compile(r"\A[0-9]+\Z")
LINK_SCHEMES = {"http", "https", "mailto", "tel"}
IMAGE_SCHEMES = {"http", "https"}
EMBED = re.compile(r"\Ahttps://www\.youtube\.com/embed/[A-Za-z0-9_-]{1,64}\Z")
HEADING_ID = re.compile(r"\A[a-z0-9]+(-[a-z0-9]+)*\Z")

# HTMLSanitizer.comment (ADR 0065), typed out separately from the tables above.
COMMENT_KEPT = {
    "p", "strong", "em", "a", "code", "pre", "ul", "ol", "li", "blockquote", "br", "h1", "h2", "h3",
    "del",
}
COMMENT_GLOBAL = {"title"}
COMMENT_PER_ELEMENT = {"a": {"href", "rel", "target"}}
COMMENT_LINK_SCHEMES = {"http", "https", "mailto", "tel"}
COMMENT_REL = "nofollow noopener"
COMMENT_TARGET = "_blank"
# The URL Standard: strip leading/trailing C0 controls and space, remove
# tab/LF/CR, then a scheme is ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":".
SCHEME = re.compile(r"\A([A-Za-z][A-Za-z0-9+.\-]*):")


def scheme_of(value):
    value = value.strip("".join(chr(c) for c in range(0x21)))
    value = value.replace("\t", "").replace("\n", "").replace("\r", "")
    match = SCHEME.match(value)
    return match.group(1).lower() if match else None


def check_attachment(child, hits, counts):
    counts["attachments"] += 1
    attrs = child.attrib
    for name in attrs:
        if name not in ATTACHMENT_ATTRIBUTES:
            hits.append(f"attribute {name} on <{ATTACHMENT}>")
    if len(child) or (child.text or ""):
        hits.append(f"<{ATTACHMENT}> has content")
    content_type = attrs.get("content-type")
    if content_type is None or not (
        content_type == "image/*" or (len(content_type) <= 127 and CONTENT_TYPE.match(content_type))
    ):
        hits.append(f"content-type {content_type!r}")
    sgid = attrs.get("sgid")
    if sgid is not None:
        match = REFERENCE.match(sgid)
        if not match or match.group(1) == "remote_image" or match.group(1) not in ATTACHMENT_KINDS:
            hits.append(f"sgid {sgid!r}")
        if "url" in attrs:
            hits.append("url with sgid")
    else:
        url = attrs.get("url")
        if url is None or not url.strip("".join(chr(c) for c in range(0x21))):
            hits.append("remote image without url")
        else:
            scheme = scheme_of(url)
            if scheme is not None and scheme not in IMAGE_SCHEMES:
                hits.append(f"url scheme {scheme!r}")
    for name in ("filesize", "width", "height"):
        if name in attrs and not DIGITS.match(attrs[name]):
            hits.append(f"{name} {attrs[name]!r} on <{ATTACHMENT}>")
    if "presentation" in attrs and attrs["presentation"] != "gallery":
        hits.append(f"presentation {attrs['presentation']!r}")


def check(node, hits, comment=False, counts=None, attachments=False):
    kept = COMMENT_KEPT if comment else KEPT
    global_attrs = COMMENT_GLOBAL if comment else GLOBAL
    per_element = COMMENT_PER_ELEMENT if comment else PER_ELEMENT
    link_schemes = COMMENT_LINK_SCHEMES if comment else LINK_SCHEMES
    for child in node:
        tag = child.tag
        if not isinstance(tag, str):
            hits.append("comment")
            continue
        if tag.startswith("{"):
            hits.append(f"foreign element {tag}")
            check(child, hits, comment, counts, attachments)
            continue
        if attachments and tag == ATTACHMENT:
            check_attachment(child, hits, counts)
            continue
        if tag not in kept:
            hits.append(f"element <{tag}>")
        allowed = global_attrs | per_element.get(tag, set())
        for name, value in child.attrib.items():
            if name not in allowed:
                hits.append(f"attribute {name} on <{tag}>")
                continue
            if not comment and tag == "iframe" and name == "src":
                if not EMBED.match(value):
                    hits.append(f"iframe src {value!r}")
            elif name in ("href", "cite") or (tag == "img" and name == "src"):
                schemes = IMAGE_SCHEMES if tag == "img" else link_schemes
                scheme = scheme_of(value)
                if scheme is not None and scheme not in schemes:
                    hits.append(f"{name} scheme {scheme!r} on <{tag}>")
            elif not comment and name == "id" and not HEADING_ID.match(value):
                hits.append(f"id {value!r} on <{tag}>")
            elif not comment and name in ("colspan", "rowspan"):
                if not SPAN.match(value) or int(value) > 1000:
                    hits.append(f"{name} {value!r} on <{tag}>")
        if comment and tag == "a":
            counts["links"] += 1
            rel = child.attrib.get("rel")
            if rel != COMMENT_REL:
                hits.append(f"rel {rel!r} on <a>")
            target = child.attrib.get("target")
            if target != COMMENT_TARGET:
                hits.append(f"target {target!r} on <a>")
        if not comment and tag == "iframe" and "src" not in child.attrib:
            hits.append("iframe without src")
        check(child, hits, comment, counts, attachments)


def main(path, preset):
    comment = preset == "comment"
    attachments = preset == "attachments"
    counts = {"links": 0, "attachments": 0}
    parsed = 0
    flagged = 0
    for line in open(path, encoding="utf-8"):
        parsed += 1
        record = json.loads(line)
        fragment = html5lib.parseFragment(
            record["output"], container="div", namespaceHTMLElements=False
        )
        hits = []
        check(fragment, hits, comment, counts, attachments)
        if hits:
            flagged += 1
            if flagged <= 20:
                print("HIT", json.dumps(record)[:400], "->", hits[:3])
    if comment:
        print(f"links-checked={counts['links']}")
    if attachments:
        print(f"attachments-checked={counts['attachments']}")
    print(f"parsed={parsed} outputs-with-findings={flagged}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="html5lib oracle for HTMLSanitizer")
    parser.add_argument("path", help="JSON lines of {\"input\": ..., \"output\": ...}")
    parser.add_argument("--preset", choices=["rich-text", "comment", "attachments"], default="rich-text")
    arguments = parser.parse_args()
    main(arguments.path, arguments.preset)
