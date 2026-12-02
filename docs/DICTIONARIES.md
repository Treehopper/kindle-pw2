# Dictionaries for KOReader via Dropbox

> Building a character dictionary for a specific book? See [CHARACTER-DICTIONARIES.md](CHARACTER-DICTIONARIES.md) for the workflow; this file is the format reference.

How to deliver dictionaries generated elsewhere to the Kindle. They travel through the Dropbox app folder and the sync script [`kindle-files/dropbox/sync.sh`](../kindle-files/dropbox/sync.sh). The script runs on every weather wake-up (every 3 h by default), whenever the Kindle goes to sleep with Wi-Fi on, and when you tap "Dropbox Sync" in the library.

## Folder layout

The Dropbox app folder is `Dropbox/Apps/<app name>/` (here `kindle-pw2-books`). Dictionaries go into the subfolder **`Wörterbücher/`** (umlauts in either Unicode form, as macOS sometimes stores them decomposed). `woerterbuecher/` and `dictionaries/` work too, in any capitalisation.

```
Dropbox/Apps/kindle-pw2-books/
├── Some Book.epub                          → documents/Some Book.epub
└── Wörterbücher/
    ├── Eisenhorn-Namen/                    → koreader/data/dict/Eisenhorn-Namen/
    │   ├── eisenhorn.ifo
    │   ├── eisenhorn.idx
    │   ├── eisenhorn.dict.dz
    │   ├── eisenhorn.syn                   (optional)
    │   ├── eisenhorn.css                   (optional)
    │   ├── eisenhorn.lua                   (optional)
    │   └── res/                            (optional, images etc.)
    └── Red-Rising-Glossar.zip              → koreader/data/dict/Red-Rising-Glossar/…  (unpacked)
```

**Mapping rule:** the Dropbox path minus the first folder (`Wörterbücher/`) becomes the path below `koreader/data/dict/` on the Kindle.

- **Loose files** are copied 1:1, subfolders included.
- **Archives** (`.zip`, `.tar.gz`, `.tgz`, `.tar.bz2`) are unpacked into `koreader/data/dict/<archive name without extension>/`.
  - If the archive contains a top-level folder, you get `…/<archive name>/<folder>/…`. That's fine, because KOReader searches recursively.
  - `.tar.xz` and `.tar.zst` are **not** supported; the Kindle's busybox can't unpack them.
  - Extensions are matched in any capitalisation (`Foo.ZIP` → `Foo/`). An archive with no name before the extension (`.zip`) is skipped.
  - **Unverified on the device so far:** the Kindle's BusyBox 1.28 `unzip` may reject zips written in "streaming" mode (some tools, possibly macOS Finder, set that flag), and `tar -j` support is unconfirmed. If an archive fails, the old version stays installed and the log says "failed … (download or unpack)"; plain folders always work.

## Sync behaviour

| | Books (outside `Wörterbücher/`) | Dictionaries (in `Wörterbücher/`) |
|---|---|---|
| New in Dropbox | downloaded | downloaded or unpacked |
| Changed in Dropbox | downloaded again | replaced. An archive is unpacked into a new folder first, which then **replaces the old folder completely**, so no leftovers remain. If unpacking fails, the old version stays. |
| Name already taken on the Kindle by a book that didn't come from the sync | **skipped**, never overwritten | – |
| Deleted in Dropbox | **kept** on the Kindle | **removed** from the Kindle, along with folders that end up empty |
| File types | `epub pdf mobi azw fb2 txt cbz djvu` | all, except `.lua` (see below) |
| When | every sync, including the quick one on timed wake-ups | full syncs only: going to sleep with Wi-Fi on, or "Dropbox Sync" |

- **How changes are detected:** by Dropbox's file revision (`rev`), not by size or date. Every upload counts as a change, even if the size stays the same.
- **What mirroring touches:** only what the sync script itself installed, as recorded in `dropbox/state.tsv` on the Kindle. Dictionaries installed any other way, e.g. the Wiktionary ones in `koreader/data/dict/wiktionary-*`, are never touched.
- **No deletions after an incomplete listing:** if the folder listing from Dropbox fails or is cut off, nothing is deleted.
- **Name clashes:** if a folder or file of the same name already exists on the Kindle and wasn't installed by the sync (e.g. `wiktionary-en-en`), the Dropbox item is **skipped** and logged. Rename it in Dropbox.
- **File names** are made FAT-safe on the Kindle: `: * ? " < > |` become `_`, and trailing dots and spaces are removed.
- **Restart KOReader** after new, changed or removed dictionaries; it only scans the dictionary folder at startup. The status line on the Kindle says "(KOReader neu starten)".
- **Log:** `dropbox/sync.log` on the Kindle USB drive

## Format: StarDict, as KOReader expects it

KOReader looks up words with `sdcv` in StarDict dictionaries. It finds every `*.ifo` below `koreader/data/dict/` (recursively, skipping `res/` folders). One dictionary is a set of files sharing the same base name in one folder.

### Required files

| File | Contents |
|---|---|
| `<name>.ifo` | Text metadata (UTF-8, `key=value` per line, see below) |
| `<name>.idx` (or `.idx.gz`) | Index: for each headword, `word\0` + offset + length into the `.dict` file |
| `<name>.dict.dz` (or `.dict`) | The entries. `.dz` must be **dictzip** (gzip with a random-access header, made with `dictzip`), **not plain gzip**. |

### `.ifo`

```
StarDict's dict ifo file
version=3.0.0
bookname=Eisenhorn – Namen und Orte
wordcount=1234
idxfilesize=45678
sametypesequence=h
lang=de-de
description=Characters, places and terms from Eisenhorn (Dan Abnett)
author=…
date=2026-12-02
```

- The first line must be exactly `StarDict's dict ifo file`.
- **`bookname=` is required.** Without it KOReader ignores the dictionary. The bookname is the name shown in KOReader and used to sort dictionaries, so keep it unique.
- `wordcount` is the number of entries in `.idx`. `idxfilesize` is the size of the **uncompressed** `.idx` in bytes.
- `sametypesequence` gives the entry type:
  - `h` means HTML. KOReader renders it, with `.css` and `.lua` as below.
  - `m` means plain text (UTF-8).
  - Use `h` for links, bold text or line breaks.
- If there's a `.syn` file: `synwordcount=<number of synonyms>`
- `idxoffsetbits=64` only for a `.dict` over 4 GB (needs `version=3.0.0`).
- `lang=<from>-<to>` (BCP 47, e.g. `en-de`, `de-de`) is optional. KOReader passes it to the lookup popup as the language of the entry text (used for hyphenation and fonts there). It does **not** pick dictionaries by the book's language.

### `.idx` (binary)

- One entry per headword: the word as UTF-8 followed by `\0`, then the **offset** (32-bit big-endian, or 64-bit with `idxoffsetbits=64`), then the **length** (32-bit big-endian) of the entry in the uncompressed `.dict`.
- **Sort order:** compare case-insensitively on ASCII (`g_ascii_strcasecmp`), and break ties with a plain byte comparison (`strcmp`). If the sort order is wrong, lookups fail for some words.

### Optional files

| File | Purpose |
|---|---|
| `<name>.syn` | **Alternative spellings and inflections** that point to an entry, e.g. "Eisenhorns" → "Eisenhorn". Each entry is the word as UTF-8 + `\0` + the 32-bit big-endian index of the target entry in `.idx`. Same sort order as `.idx`. Needs `synwordcount=` in the `.ifo`. |
| `<name>.css` | Stylesheet for HTML entries (`sametypesequence=h`). KOReader loads it automatically next to the `.ifo`. Keep it simple: MuPDF renders it, and the screen is grayscale. |
| `<name>.lua` | Optional Lua function that cleans up the HTML of each entry before display. **KOReader runs it as root**, so the sync skips `.lua` files unless `ALLOW_LUA=1` is set in `dropbox/config` on the Kindle. Only enable that if nobody else can write to the Dropbox app folder. Example: `return function(html) return (html:gsub("<hr>", "<hr/>")) end` |
| `res/` | Images and other resources referenced from HTML entries by relative path (`<img src="map.png">`). Not scanned for `.ifo` files. |

### Generating and testing

- **Generator tool:** [PyGlossary](https://github.com/ilius/pyglossary) converts from TSV, JSON and other formats and writes correct StarDict, including sorting, `.syn` and dictzip. Example:
  `pyglossary glossary.tsv out/eisenhorn.ifo --write-format=Stardict`
  A TSV with `headword<TAB>definition` and `|` between alternative headwords is enough.
- **Test on the Mac before uploading:** `sdcv --data-dir out/ Eisenhorn`. It's the same lookup engine KOReader uses (`brew install sdcv`).
- **Size:** the PW2 has about 2.3 GB free. Big `res/` folders slow down the sync, but not lookups.
- **Several dictionaries:** use one folder or archive per dictionary. In KOReader you can choose and order them under 🔍 → **Dictionary settings**.
