#!/usr/bin/env python3
"""Make character names in an EPUB tappable in KOReader.

Every occurrence of a name variant in the body text becomes a link to a short entry in an
appended, non-linear "characters.xhtml". The links are marked as footnote references
(epub:type="noteref" -> epub:type="footnote"), so KOReader shows the entry as a popup instead
of jumping there (KOReader: menu > Settings/document > Links > "Show footnotes in popup").
Links are styled like normal text.

Input JSON: same format as tools/make_stardict.py. Optional top-level "ambiguous" maps a shared
variant to the entries it can mean, e.g. {"entries": [...], "ambiguous": {"Betancore": ["midas", "medea"]}}:
the entry whose own name was mentioned most recently in reading order wins (first id as fallback).
Optional "switch_at": {"Betancore": {"40": "medea"}} instead fixes the meaning from that spine
position (0-based) on, which is more reliable when the meaning changes with the story.

Usage: link_names.py in.epub entries.json out.epub
"""
import html
import json
import os
import posixpath
import re
import sys
import zipfile
import xml.etree.ElementTree as ET

OPF_NS = {"o": "http://www.idpf.org/2007/opf"}
SKIP_TAGS = {"a", "h1", "h2", "h3", "h4", "h5", "h6", "head", "title", "script", "style"}


def main():
    src, entries_path, out = sys.argv[1:4]
    data = json.load(open(entries_path, encoding="utf-8"))
    entries = data["entries"] if isinstance(data, dict) else data
    ambiguous = data.get("ambiguous", {}) if isinstance(data, dict) else {}
    switch_at = data.get("switch_at", {}) if isinstance(data, dict) else {}
    by_id = {e["id"]: e for e in entries}

    variant_to_id = {}
    for e in entries:
        for v in e["variants"]:
            variant_to_id.setdefault(v, e["id"])
    for v in ambiguous:
        variant_to_id[v] = None  # resolved at match time
    names = sorted(variant_to_id, key=len, reverse=True)
    pattern = re.compile(r"(?<![\w\-])(" + "|".join(map(re.escape, names)) + r")(?![\w\-])")

    zin = zipfile.ZipFile(src)
    container = zin.read("META-INF/container.xml").decode()
    opf_path = re.search(r'full-path="([^"]+)"', container).group(1)
    opf_dir = posixpath.dirname(opf_path)
    opf = zin.read(opf_path).decode("utf-8")
    tree = ET.fromstring(opf)
    manifest = {i.get("id"): i for i in tree.findall(".//o:manifest/o:item", OPF_NS)}
    spine = [manifest[i.get("idref")].get("href") for i in tree.findall(".//o:spine/o:itemref", OPF_NS)]
    spine_paths = [posixpath.normpath(posixpath.join(opf_dir, h)) for h in spine]

    # put characters.xhtml next to the first text document
    text_dir = posixpath.dirname(spine_paths[1] if len(spine_paths) > 1 else spine_paths[0])
    chars_path = posixpath.join(text_dir, "characters.xhtml")
    chars_href = posixpath.relpath(chars_path, opf_dir or ".")

    last_seen = {}  # id -> position counter of last direct mention, for ambiguous variants
    counter = 0
    linked = {}
    new_files = {}

    def link(m, rel):
        nonlocal counter
        word = m.group(1)
        cid = variant_to_id[word]
        if cid is None and word in switch_at:
            cid = ambiguous[word][0]
            for pos, target in sorted(switch_at[word].items(), key=lambda x: int(x[0])):
                if spine_pos >= int(pos):
                    cid = target
        elif cid is None:
            cands = ambiguous[word]
            cid = max(cands, key=lambda c: last_seen.get(c, -1)) if any(c in last_seen for c in cands) else cands[0]
        else:
            counter += 1
            last_seen[cid] = counter
        linked[cid] = linked.get(cid, 0) + 1
        return f'<a class="cn" epub:type="noteref" href="{rel}#c-{cid}">{word}</a>'

    for spine_pos, path in enumerate(spine_paths):
        if not path.endswith((".xhtml", ".html", ".htm")):
            continue
        doc = zin.read(path).decode("utf-8")
        rel = posixpath.relpath(chars_path, posixpath.dirname(path))
        body_at = doc.find("<body")
        if body_at < 0:
            continue
        head, body = doc[:body_at], doc[body_at:]
        parts = re.split(r"(<[^>]+>)", body)
        stack = []
        for i, part in enumerate(parts):
            if part.startswith("<"):
                m = re.match(r"<(/?)([a-zA-Z0-9]+)", part)
                if m and not part.endswith("/>"):
                    tag = m.group(2).lower()
                    if m.group(1):
                        if tag in stack:
                            while stack and stack.pop() != tag:
                                pass
                    else:
                        stack.append(tag)
                continue
            if part and not (SKIP_TAGS & set(stack)):
                parts[i] = pattern.sub(lambda mm: link(mm, rel), part)
        doc = head + "".join(parts)
        if 'xmlns:epub=' not in doc:
            doc = re.sub(r"<html\b", '<html xmlns:epub="http://www.idpf.org/2007/ops"', doc, count=1)
        new_files[path] = doc

    # the character list (only characters that occur in the book)
    items = []
    for cid in sorted(linked, key=lambda c: by_id[c]["name"].lower()):
        e = by_id[cid]
        name, desc = html.escape(e["name"], quote=False), html.escape(e["desc"], quote=False)
        items.append(f'<aside epub:type="footnote" id="c-{cid}"><p><b>{name}</b>. {desc}</p></aside>')
    new_files[chars_path] = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">\n'
        '<head><title>Characters</title><style>aside{display:block;margin:0 0 0.8em 0}</style></head>\n'
        '<body><h1 id="characters">Characters</h1>\n' + "\n".join(items) + "\n</body></html>\n")

    # register it in the OPF: manifest + non-linear spine item at the very end
    opf = opf.replace("</manifest>",
                      f'<item id="characters" href="{chars_href}" media-type="application/xhtml+xml"/></manifest>', 1)
    opf = opf.replace("</spine>", '<itemref idref="characters" linear="no"/></spine>', 1)
    new_files[opf_path] = opf

    # links look like normal text
    css = [n for n in zin.namelist() if n.endswith(".css")]
    for c in css:
        new_files[c] = zin.read(c).decode("utf-8", "ignore") + "\na.cn { color: inherit; text-decoration: none; }\n"

    with zipfile.ZipFile(out, "w") as zout:
        zout.writestr(zipfile.ZipInfo("mimetype"), zin.read("mimetype"), compress_type=zipfile.ZIP_STORED)
        for name in zin.namelist():
            if name == "mimetype":
                continue
            content = new_files.pop(name, None)
            zout.writestr(name, content.encode("utf-8") if content is not None else zin.read(name),
                          compress_type=zipfile.ZIP_DEFLATED)
        for name, content in new_files.items():  # new files (characters.xhtml)
            zout.writestr(name, content.encode("utf-8"), compress_type=zipfile.ZIP_DEFLATED)
    print(f"{sum(linked.values())} links to {len(linked)} characters -> {out}")
    for cid, n in sorted(linked.items(), key=lambda x: -x[1])[:10]:
        print(f"  {n:5} {by_id[cid]['name']}")


if __name__ == "__main__":
    main()
