#!/usr/bin/env python3
"""Build a KOReader-ready StarDict dictionary (HTML entries) from a JSON list of entries.

Input JSON: [{"id": "...", "name": "Headword", "variants": ["Other", "Spellings"], "desc": "Text"}, ...]
Every variant (and its possessive with ' and ’) becomes a synonym pointing to the entry, so a
long-press on "Fischig’s" finds "Godwyn Fischig". A variant shared by several entries finds all of them.

Usage: make_stardict.py entries.json out_dir basename "Book name shown in KOReader" [lang]
Writes out_dir/basename.{ifo,idx,dict,syn,css}. See docs/DICTIONARIES.md for the format.
"""
import html
import json
import os
import struct
import sys


def sort_key(word):
    # StarDict order: ASCII case-insensitive compare, ties broken by a plain byte compare
    b = word.encode("utf-8")
    return bytes(c + 32 if 65 <= c <= 90 else c for c in b), b


def main():
    src, out_dir, base, bookname = sys.argv[1:5]
    lang = sys.argv[5] if len(sys.argv) > 5 else ""
    data = json.load(open(src, encoding="utf-8"))
    entries = data["entries"] if isinstance(data, dict) else data
    # shared variants (see tools/link_names.py) become synonyms of every entry they may mean
    for word, ids in (data.get("ambiguous", {}) if isinstance(data, dict) else {}).items():
        for e in entries:
            if e["id"] in ids:
                e.setdefault("variants", []).append(word)
    os.makedirs(out_dir, exist_ok=True)

    # headwords -> html
    heads = []
    for e in entries:
        body = f"<p><b>{html.escape(e['name'], quote=False)}</b></p><p>{html.escape(e['desc'], quote=False)}</p>"
        heads.append((e["name"], body, e))
    heads.sort(key=lambda h: sort_key(h[0]))

    dict_data, idx = bytearray(), bytearray()
    index_of = {}
    for i, (word, body, e) in enumerate(heads):
        data = body.encode("utf-8")
        idx += word.encode("utf-8") + b"\0" + struct.pack(">II", len(dict_data), len(data))
        dict_data += data
        index_of[e["id"]] = i

    syns = set()
    for e in entries:
        forms = set(e.get("variants", [])) | {e["name"]}
        for v in list(forms):
            forms |= {v + "'s", v + "’s"}
        for f in forms:
            if f != e["name"]:
                syns.add((f, index_of[e["id"]]))
    syn = bytearray()
    for word, i in sorted(syns, key=lambda s: (sort_key(s[0]), s[1])):
        syn += word.encode("utf-8") + b"\0" + struct.pack(">I", i)

    p = os.path.join(out_dir, base)
    open(p + ".dict", "wb").write(dict_data)
    open(p + ".idx", "wb").write(idx)
    open(p + ".syn", "wb").write(syn)
    open(p + ".css", "w").write("p { margin: 0 0 0.4em 0; }\n")
    ifo = ["StarDict's dict ifo file", "version=2.4.2", f"bookname={bookname}",
           f"wordcount={len(heads)}", f"synwordcount={len(syns)}", f"idxfilesize={len(idx)}",
           "sametypesequence=h", "description=Generated with tools/make_stardict.py"]
    if lang:
        ifo.append(f"lang={lang}")
    open(p + ".ifo", "w", encoding="utf-8").write("\n".join(ifo) + "\n")
    print(f"{len(heads)} entries, {len(syns)} synonyms -> {p}.*")


if __name__ == "__main__":
    main()
