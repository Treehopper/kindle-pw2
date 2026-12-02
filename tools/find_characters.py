#!/usr/bin/env python3
"""Find character-name candidates in an EPUB and show how each one is introduced.

Step 1 of a character dictionary (see docs/CHARACTER-DICTIONARIES.md):

  find_characters.py book.epub out_dir                 # candidates.tsv + intros.md for all frequent names
  find_characters.py book.epub out_dir --min 3         # include rarer names
  find_characters.py book.epub out_dir --names "Fischig Bequin"   # intros for chosen names only

Writes:
  out_dir/chapters.json   text of every spine document, in reading order
  out_dir/candidates.tsv  count<TAB>first spine position<TAB>name   (capitalised words inside sentences)
  out_dir/intros.md       per name: the first mention with context, plus sentences describing looks or
                          role from the chapter where the name first appears (and the next one)

Only the introduction chapters are used on purpose: descriptions written from them can't spoil later events.
"""
import argparse
import collections
import html
import json
import os
import posixpath
import re
import zipfile
import xml.etree.ElementTree as ET

OPF_NS = {"o": "http://www.idpf.org/2007/opf"}
# words that are capitalised inside sentences but aren't names (extend per book as needed)
STOP = set("""I I'm I'd I'll I've The A An He She It They We You His Her Its My Our Their This That These Those
There Then When What Where Who Why How But And Or So If As At In On Of To For With By From No Not Yes Sir Lord
Lady Mister Mr Mrs Miss Doctor Captain Sergeant God Emperor""".split())
LOOKS = re.compile(r"\b(hair|eyes?|face|tall|short|thin|lean|heavy|stocky|beard|scar\w*|skin|wore|wearing|dressed|"
                   r"robes?|coat|augmetic\w*|old|young|elderly|bald|grey|uniform|armour|cloak|suit|big|small|slender|"
                   r"handsome|pale|dark|tattoo\w*|built|years|was a|is a)\b", re.I)


def chapters_of(epub):
    z = zipfile.ZipFile(epub)
    opf_path = re.search(r'full-path="([^"]+)"', z.read("META-INF/container.xml").decode()).group(1)
    tree = ET.fromstring(z.read(opf_path))
    man = {i.get("id"): i.get("href") for i in tree.findall(".//o:manifest/o:item", OPF_NS)}
    out = []
    for ref in tree.findall(".//o:spine/o:itemref", OPF_NS):
        path = posixpath.normpath(posixpath.join(posixpath.dirname(opf_path), man[ref.get("idref")]))
        raw = z.read(path).decode("utf-8", "ignore")
        body = re.sub(r"(?s)^.*?<body[^>]*>|</body>.*$", "", raw)
        text = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", body))).strip()
        out.append({"href": path, "text": text})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("epub")
    ap.add_argument("out_dir")
    ap.add_argument("--min", type=int, default=6, help="minimum number of mentions (default 6)")
    ap.add_argument("--names", help="space-separated names to report instead of all candidates")
    a = ap.parse_args()
    os.makedirs(a.out_dir, exist_ok=True)

    ch = chapters_of(a.epub)
    json.dump(ch, open(os.path.join(a.out_dir, "chapters.json"), "w"), ensure_ascii=False)

    counts, first = collections.Counter(), {}
    for k, c in enumerate(ch):
        # capitalised words (and two-word names) that follow a lowercase word or comma: not sentence starts
        for m in re.finditer(r"(?<=[a-z,;:] )([A-Z][a-z'’]+(?: [A-Z][a-z'’]+)?)", c["text"]):
            w = re.sub(r"['’]s$", "", m.group(1))
            if w.split()[0] in STOP:
                continue
            counts[w] += 1
            first.setdefault(w, k)
    with open(os.path.join(a.out_dir, "candidates.tsv"), "w") as f:
        for w, n in counts.most_common():
            if n >= a.min:
                f.write(f"{n}\t{first[w]}\t{w}\n")

    names = a.names.split() if a.names else [w for w, n in counts.most_common() if n >= a.min and " " not in w]
    with open(os.path.join(a.out_dir, "intros.md"), "w") as f:
        for n in names:
            pat = re.compile(r"\b" + re.escape(n) + r"\b")
            k0 = next((k for k, c in enumerate(ch) if pat.search(c["text"])), None)
            if k0 is None:
                continue
            t = ch[k0]["text"]
            i = pat.search(t).start()
            f.write(f"## {n}  (first in spine position {k0}, {counts.get(n, 0)}+ mentions)\n\n")
            f.write(f"First mention: …{t[max(0, i - 200):i + 300]}…\n\n")
            found = 0
            for k in (k0, k0 + 1):
                if k >= len(ch) or found >= 4:
                    break
                sents = re.split(r"(?<=[.!?’])\s+", ch[k]["text"])
                for j, s in enumerate(sents):
                    window = " ".join(sents[j:j + 2])
                    if pat.search(s) and LOOKS.search(window) and found < 4:
                        f.write(f"- {window[:350]}\n")
                        found += 1
            f.write("\n")
    print(f"{len(ch)} spine documents; {sum(1 for n in counts.values() if n >= a.min)} candidates "
          f"-> {a.out_dir}/candidates.tsv, intros.md")


if __name__ == "__main__":
    main()
