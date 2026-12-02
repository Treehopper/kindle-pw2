# Creating a character dictionary for a book

How to build a spoiler-free "who is who" dictionary for one book. Long-press a name in KOReader and you get a short description of that character's looks and role. The first one made this way was for the *Eisenhorn* omnibus (92 characters).

This guide covers the workflow. The folder layout and the StarDict format that KOReader expects are in [DICTIONARIES.md](DICTIONARIES.md).

## Overview

```
book.epub ──find_characters.py──► candidates + intro passages ──(you write)──► characters.json
characters.json ──make_stardict.py──► StarDict dictionary ──dropbox_upload.py──► Dropbox/Wörterbücher/
                                                                    Kindle sync ──► koreader/data/dict/
optional: characters.json ──link_names.py──► EPUB with tappable names (footnote popups)
```

All tools are in [`tools/`](../tools/) and need only Python 3 (no extra packages).

**Keep the working files out of the repo** (in `work/<book>/`, which is ignored): the book, the extracted text and the character data are all derived from a copyrighted book.

## 1. Get the book as EPUB

- The tools need an **EPUB**. Normally that's simply the file you put into Dropbox for the Kindle; nothing to convert.
- **Only for old books** that exist only as `.azw3` (e.g. from the Send to Kindle days): a DRM-free `.azw3` converts with Calibre: `ebook-convert book.azw3 book.epub` (Calibre: `brew install --cask calibre`, the converter is at `/Applications/calibre.app/Contents/MacOS/ebook-convert`).
- Books with DRM can't be used.
- **Use exactly the file that will be on the Kindle.** That matters for the optional tappable names in step 6.

## 2. Find the characters and how they're introduced

```sh
python3 tools/find_characters.py work/mybook/book.epub work/mybook/analysis
```

This writes:
- `candidates.tsv`: capitalised words and two-word names that appear inside sentences, with their count and first position. It holds **people, but also places, ships, organisations and weapons**, so sort them out by hand.
- `intros.md`: for each candidate, the **first mention** with some context, plus up to four sentences about looks or role from the chapter where it first appears (and the one after).

Options:
- `--min 3` also lists rarer names (default: at least 6 mentions).
- `--names "Kurvel Wrex"` reports only these names, e.g. to look at a few of them again.

Also check the full names in `candidates.tsv` (e.g. "Gorgone Locke", "Commodus Voke") to collect spelling variants and first names.

## 3. Write the character list

Write `work/mybook/characters.json`:

```json
{
  "entries": [
    {
      "id": "fischig",
      "name": "Godwyn Fischig",
      "variants": ["Godwyn Fischig", "Fischig", "Godwyn"],
      "desc": "A Chastener of the Adeptus Arbites, first met on Hubris. Heavy-set, with a loop of shiny pink scar tissue under one milky eye; dresses in brown."
    }
  ],
  "ambiguous": { "Betancore": ["midas", "medea"] },
  "switch_at": { "Betancore": { "40": "medea" } }
}
```

| Field | Meaning |
|---|---|
| `id` | short unique key (lowercase, no spaces) |
| `name` | headword shown in KOReader, usually the full name |
| `variants` | every form the book uses: full name, surname, first name, other spellings ("Alizabeth" / "Alizebeth"). **Possessives are added automatically** ("Fischig's", "Fischig’s"). |
| `desc` | the description (plain text) |
| `ambiguous` | optional: a variant shared by several characters (father and daughter with the same surname). The dictionary shows all of them. |
| `switch_at` | optional, only for tappable names (step 6): from this spine position on (0-based, see `first` in `candidates.tsv`), the shared variant means a different character |

A plain list of entries (without `ambiguous` and `switch_at`) works too.

### Rules for spoiler-free descriptions

These are the rules the Eisenhorn dictionary follows:

1. **Only the introduction:** looks and role come from the passages in `intros.md`, meaning the chapter where the character first appears. Nothing from later chapters, and nothing from outside knowledge of the book or series.
2. **Only traits that don't change:** leave out anything that may change in the course of the book: rank and job titles that get promoted, injuries and appearance after events, loyalties, "still alive" or "dead", relationships that develop. Write "a close associate of Voke", not "Voke's assistant" if he gets promoted later.
3. **No interpretation:** describe what the book shows ("a wealthy ship master"), not what the reader will later learn ("a smuggler").
4. **Hints are spoilers too:** a description like "a man Medea has sworn to avenge her father on" gives away an event. Keep it neutral ("a man Eisenhorn has long been searching for").
5. **Mysterious names stay out:** if a name is a riddle in the story (a word dragged from someone's mind, a place nobody understands yet), any explanation spoils it. Either leave it out or describe only how it's introduced ("a name drawn from the mind of a captured janissary").
6. **People only, plus groups the reader needs:** places, ships and weapons get no entry. A family name used on its own ("Glaw") can get a neutral entry for the house.
7. **Short:** one or two sentences of role, one of looks. It's a reminder, not a summary.

Which language: the descriptions can be in any language. Write the `lang=` of the dictionary accordingly (step 4).

## 4. Build the dictionary

```sh
python3 tools/make_stardict.py work/mybook/characters.json work/mybook/dict/MyBook-Characters \
    mybook-characters "My Book – Characters" en-en
```

This creates `mybook-characters.{ifo,idx,dict,syn,css}` in `work/mybook/dict/MyBook-Characters/`. The fourth argument is the name KOReader shows in the lookup popup. The last one is the `lang=` value (`<word language>-<description language>`).

**Test it on the Mac** with the same lookup engine KOReader uses (`brew install sdcv`):

```sh
sdcv -n --data-dir work/mybook/dict/MyBook-Characters "Fischig’s"
```

Delete the `*.oft` cache files sdcv may create in the folder before uploading.

## 5. Deliver it to the Kindle

```sh
python3 tools/dropbox_upload.py work/mybook/dict/MyBook-Characters /Wörterbücher/
```

- **Uploading needs the Mac-only Dropbox write token** in `~/.config/kindle-dropbox/` (see README, step 10). The Kindle itself can only read.
- **Without the uploader:** drop the folder into `Dropbox/Apps/kindle-pw2-books/Wörterbücher/` by any other means (Dropbox website or app).
- **On the Kindle:** tap "Dropbox Sync" in the library (or wait for the next sync), then **restart KOReader**. It only loads new dictionaries at startup.
- **Updating:** upload the changed files again under the same names. The sync replaces the old version. Deleting the folder in Dropbox removes the dictionary from the Kindle.

**Using it:** long-press a name while reading. To put the character dictionary first, or to turn it off for other books: tap the top edge, then 🔍, then **Dictionary settings**.

## 6. Optional: tappable names in the book

```sh
python3 tools/link_names.py work/mybook/book.epub work/mybook/characters.json work/mybook/book-linked.epub
python3 tools/dropbox_upload.py work/mybook/book-linked.epub /     # then rename, or upload as book.epub
```

- **What it does:** every name in the text becomes a link to a short entry in a character appendix at the end of the book. KOReader shows the entry as a popup when you tap the name.
- **Needed in KOReader:** tap the top edge, then ⚙, then **Links**, then turn on **"Show footnotes in popup"** (it's off by default).
- **Downsides:** a tap right on a name opens the popup instead of turning the page. And the book file is modified, so a reading position can shift slightly when you replace a book you're already reading.
- **For Eisenhorn** this was built and then dropped in favour of long-press only. The tool stays available.

## Checklist

- [ ] EPUB is the same file that's on the Kindle (or will be)
- [ ] candidates sorted: people only, places, ships and weapons removed
- [ ] every spelling and first name of a character in `variants`
- [ ] descriptions only from `intros.md`, only traits that don't change, no hints
- [ ] dictionary tested with `sdcv`, including a possessive form
- [ ] uploaded to `Wörterbücher/`, synced, KOReader restarted
