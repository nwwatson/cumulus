"""Browser-side oracle: parse rendered HTML with html5lib (spec-compliant
tokenizer) and report any attribute named onxx*/onyy* or any element whose tag
name begins with zz/yy. Those are the payloads; either means an escaped runtime
String landed in an attribute-name or element-name position in a browser."""
import json, sys
sys.path.insert(0, "./pylib")
import html5lib

def walk(el, hits):
    tag = el.tag.split("}")[-1] if isinstance(el.tag, str) else ""
    if tag.startswith("zz") or tag.startswith("yy"):
        hits.append(f"element <{tag}>")
    for k in el.attrib:
        name = k.split("}")[-1]
        if name.startswith("onxx") or name.startswith("onyy"):
            hits.append(f"attr {name} on <{tag}>")
    for child in el:
        walk(child, hits)

path = sys.argv[1]
limit = int(sys.argv[2]) if len(sys.argv) > 2 else 10**9
n = 0
found = 0
seen_src = set()
for line in open(path):
    n += 1
    if n > limit:
        break
    obj = json.loads(line)
    doc = html5lib.parse(obj["html"], namespaceHTMLElements=False)
    hits = []
    walk(doc, hits)
    if hits:
        found += 1
        key = obj.get("src") or obj.get("name")
        if key not in seen_src:
            seen_src.add(key)
            print("HIT", json.dumps(obj)[:400], "->", hits[:3])
print(f"parsed={min(n, limit)} rendered-html-with-injection={found} distinct-templates={len(seen_src)}")
