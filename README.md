# Kindle Paperwhite 2 – Custom Reader Project

Turning an old Kindle Paperwhite into a customised e-reader with extra info on words and names, and a weather report with ice warnings on the screensaver – while keeping Amazon's Send to Kindle working.

## Table of contents

- [Device](#device)
- [Status](#status)
- [Goals](#goals)
- [Backup and rollback](#backup-and-rollback)
  - [Backup (before the jailbreak)](#backup-before-the-jailbreak)
  - [File lists per step](#file-lists-per-step)
  - [Rollback options](#rollback-options)
- [Jailbreak and install steps](#jailbreak-and-install-steps)
  - [Step 1: Jailbreak with WinterBreak](#step-1-jailbreak-with-winterbreak)
  - [Step 2: KUAL and MRPI](#step-2-kual-and-mrpi)
  - [Step 3: KOReader](#step-3-koreader)
  - [Step 4: Restore the Kindle Store](#step-4-restore-the-kindle-store)
  - [Step 5: USBNetwork (SSH)](#step-5-usbnetwork-ssh)
  - [Step 6: Dictionaries](#step-6-dictionaries)
  - [Step 7: Open books in KOReader by default](#step-7-open-books-in-koreader-by-default)
  - [Step 8: Weather screensaver](#step-8-weather-screensaver)
  - [Step 9: Books and dictionaries from Dropbox](#step-9-books-and-dictionaries-from-dropbox)
  - [Step 10: Character dictionaries and tappable names](#step-10-character-dictionaries-and-tappable-names)
  - [Step 11: Library cleanup (2026-12-04)](#step-11-library-cleanup-2026-12-04)
  - [Step 12: KOReader reading style](#step-12-koreader-reading-style)
  - [Later](#later)
- [Automation](#automation)
- [Manual steps on the Kindle](#manual-steps-on-the-kindle)
  - [Manual step 1: Airplane mode and restart](#manual-step-1-airplane-mode-and-restart)
  - [Manual step 2: Run WinterBreak from the Kindle Store](#manual-step-2-run-winterbreak-from-the-kindle-store)
  - [Manual step 3: Open KUAL](#manual-step-3-open-kual)
  - [Manual step 4: Launch KOReader](#manual-step-4-launch-koreader)
  - [Manual step 5: Check the Store and Send to Kindle](#manual-step-5-check-the-store-and-send-to-kindle)
- [Repository layout](#repository-layout)
- [Day-to-day use](#day-to-day-use)
- [Reviews](#reviews)
- [Lessons learned](#lessons-learned)
  - [Kindle file formats and KOReader](#kindle-file-formats-and-koreader)
  - [Kindle system (firmware 5.12.2.2)](#kindle-system-firmware-51222)
  - [Tools and sources](#tools-and-sources)
- [Notes and risks](#notes-and-risks)
- [Help](#help)

## Device

| | |
|---|---|
| Model | Kindle Paperwhite 2 (6th generation, 2013) |
| Firmware | 5.12.2.2 (final version for this model, no further updates) |
| Computer | macOS |

## Status

Jailbroken on 2026-12-02. Installed and tested:

| Component | Version | Source |
|---|---|---|
| WinterBreak (incl. hotfix) | v2.1.0, jb.sh v2.6.0 | https://github.com/KindleModding/WinterBreak/releases |
| KUAL | PEKI v1.0 | https://github.com/KindleTweaks/PEKI/releases |
| MRPI | khf build | https://fw.notmarek.com/khf/ |
| KOReader | v2026.07.1 (`kindlepw2`) | https://github.com/koreader/koreader/releases |
| USBNetwork (SSH) | 0.22.N-r19297 (`install_pw2_and_up`) | NiLuJe's snapshots: https://www.mobileread.com/forums/showthread.php?t=225030 |
| Dictionaries | Wiktionary EN–EN, WikDict + Wiktionary EN–DE | via KOReader's dictionary list |
| KOReader autostart + library shortcut | this repo (`kindle-files/`) | |
| Weather image | this repo (`weather/`), rendered hourly by GitHub Actions | Open-Meteo, DWD via Bright Sky |
| Dropbox sync (books + dictionaries) | this repo (`kindle-files/dropbox/`) | Dropbox API |

**Verified on the device (2026-12-02):**
- timed wake-up every `INTERVAL_MIN`: Wi-Fi in about 1 s, image redrawn, Dropbox quick sync, Wi-Fi torn down again
- quiet hours: the next wake-up is moved to the end of the quiet period
- Dropbox sync: books land in `documents/`; `.zip` (including Finder/`ditto` zips) and `.tar.bz2` unpack on the device
- USB drive mode still works while the weather job runs (it runs from a copy in `/var/tmp`)
- KOReader autostart after boot; dictionaries; library shortcuts

Battery: 100 % → 92 % in about 43 hours with 3-hour wake-ups (about 4.5 % per day, roughly 3 weeks per charge).

Weather is kept fresh by the Kindle itself since 2026-12-05: a fine-grained token (repo `kindle-pw2` only, Actions read/write) is in `weather/config` on the Kindle and in `~/.config/kindle-weather/` on the Mac. It is never committed. Tested: the render request is answered with a new image in about 20 s, and the token can't write repo contents (HTTP 403). GitHub's own schedule fired only 3 times in the first 48 h and is just a fallback.

## Goals

1. **Jailbreak the Kindle** so it can run custom software.
2. **Install KOReader** as an alternative reader alongside the stock Kindle UI.
3. **Extra info on words and names** while reading:
   - Dictionary and Wikipedia lookups (built into KOReader)
   - Custom dictionaries (StarDict format) for characters, places and terms from specific books
   - Later, possibly a KOReader plugin (Lua) for smarter, book-aware info
4. **Weather on the screensaver** (for Haar near Munich), including official ice and frost warnings:
   - Render it as a PNG in the cloud (GitHub Actions), since the PW2 is slow
   - The Kindle downloads the image every few hours and uses it as its sleep screen
   - Later: a calendar via an ICS link
5. **New books come as EPUB via Dropbox** (from 2026-12-02). Send to Kindle by email is no longer used, because Amazon converts the EPUBs into a format KOReader can't open. Send to Kindle still works on the device, as checked during setup, and Amazon purchases still open in the stock reader.

## Backup and rollback

### Backup (before the jailbreak)
- Turn off Spotlight on the Kindle volume: `mdutil -i off /Volumes/Kindle`
- Copy the whole USB volume, including hidden folders: `rsync -a --exclude='.Spotlight-V100' --exclude='.fseventsd' /Volumes/Kindle/ <backup>/volume/`
- Keep a separate copy of the original `.active_content_sandbox`, which WinterBreak overwrites
- Save a SHA-256 list of every file and a `.tar.gz` of the backup
- Check the backup with `rsync -anc` against the device before continuing
- Current backup: `~/kindle-backups/2026-12-02-pre-jailbreak/` plus the `.tar.gz` next to it

USB only gives access to the user partition. System data (`/var/local`) can only be backed up over SSH after USBNetwork is set up.

### File lists per step
Before and after each copy, a list of the Kindle's files is saved to `work/manifests/`. Comparing the two shows exactly what each step added.

### Rollback options

| Level | When | How |
|---|---|---|
| 1. Undo one step | A step misbehaves | Delete the files that step added (see `work/manifests/`). KOReader is just `koreader/` plus `extensions/koreader/`. |
| 2. Restore content | Books, reading positions or settings lost | Copy `documents/` (with the `.sdr` folders), `system/` and `.active_content_sandbox` back from the backup. |
| 3a. Remove the system changes | Keep the jailbreak, drop the extras | Over SSH: `mount -o remount,rw /; rm /etc/upstart/koreader-autostart.conf /etc/upstart/weather-screensaver.conf; mount -o remount,ro /`. Uninstall USBNetwork with `Update_usbnet_0.22.N_uninstall.bin` (in `work/usbnet/`) through KUAL → Helper → Install MR Packages. Then delete `koreader/`, `extensions/koreader`, `weather/`, `dropbox/` and the `documents/*.sh` shortcuts over USB. The file lists in `work/manifests/` only cover the USB drive, not these system files. |
| 3. Remove the jailbreak | Back to stock | Follow https://kindlemodding.org/jailbreaking/faq/unjailbreaking.html: run `ota.sh` to re-enable updates, install the firmware `.bin` from https://ftvdb.com/kindle/firmware/ via **Update Your Kindle** (unverified: the Kindle may refuse to reinstall the same version 5.12.2.2; check the guide before relying on it), then factory reset. Then do level 2. |
| 4. Device won't boot | Unlikely, since WinterBreak doesn't flash firmware | Diagnostics mode or serial connection, with help from the wiki or Discord. |

## Jailbreak and install steps

Make the [backup](#backup-and-rollback) first.

### Step 1: Jailbreak with WinterBreak
- Check compatibility first with the [Jailbreaking Wizard](https://kindlemodding.org/jailbreak-wizard.html). WinterBreak works on firmware below 5.18.1, and `jb.sh` has a PW2 target.
- Guide: https://kindlemodding.org/jailbreaking/WinterBreak/
- Download: `WinterBreak.tar.gz` from https://github.com/KindleModding/WinterBreak/releases
- Requires Wi-Fi and a Kindle signed in to Amazon. It runs through the Kindle Store and downloads `https://kindlemodding.org/jb.sh` while running.
- **Installs the hotfix too**, into `/var/local/kmc`, so there's no separate hotfix step. It also adds support for running `.sh` files from the library.
- On the Mac: extract into a folder and copy everything, including the hidden `.active_content_sandbox` folder, to the Kindle root
- On the Kindle: [Manual step 1](#manual-step-1-airplane-mode-and-restart), then [Manual step 2](#manual-step-2-run-winterbreak-from-the-kindle-store)
- Success: `documents/JAILBROKEN.txt` and `libkh/bin/fbink` appear on the Kindle

### Step 2: KUAL and MRPI
- App launcher and package installer
- Guide: https://kindlemodding.org/jailbreaking/Legacy/post-jailbreak/installing-kual-mrpi/ (the old URL without `Legacy/` returns 404)
- KUAL: `PEKI.zip` from https://github.com/KindleTweaks/PEKI/releases. It contains `KUAL.sh` and `KUAL.jar`.
- MRPI: `kual-mrinstaller-khf.tar.xz` from https://fw.notmarek.com/khf/ (the wiki's `.zip` link returns 404). It includes PW2 builds.
- On the Mac: copy the MRPI `extensions` and `mrpackages` folders to the Kindle root, and `KUAL.sh` and `KUAL.jar` into `documents`
- On the Kindle: [Manual step 3](#manual-step-3-open-kual)

### Step 3: KOReader
- Package: `koreader-kindlepw2-*.zip` from https://github.com/koreader/koreader/releases
- On the Mac: copy the `koreader` folder to the Kindle root, and merge `extensions/koreader` into the existing `extensions` folder
- On the Kindle: [Manual step 4](#manual-step-4-launch-koreader)

### Step 4: Restore the Kindle Store
- WinterBreak replaces the Store's start page with its Mesquito launcher. It's not needed after the jailbreak.
- On the Mac: replace `.active_content_sandbox` with the original from the backup, and delete the `apps` and `mesquito` folders. Keep a copy of the WinterBreak files to repeat the jailbreak later.
- On the Kindle: [Manual step 5](#manual-step-5-check-the-store-and-send-to-kindle)

### Step 5: USBNetwork (SSH)
- kindle-usbnetlite does **not** work here: it needs firmware 5.16.3 or newer
- Package: `kindle-usbnet-0.22.N-r19297.tar.xz` from https://storage.gra.cloud.ovh.net/v1/AUTH_2ac4bfee353948ec8ea7fd1710574097/mr-public/Touch/kindle-usbnet-0.22.N-r19297.tar.xz
- On the Mac: copy `Update_usbnet_0.22.N_install_pw2_and_up.bin` into `mrpackages`. Keep `Update_usbnet_0.22.N_uninstall.bin` for rollback.
- On the Kindle: **KUAL → Helper → Install MR Packages**. The log should end with "Success! :)".
- SSH key: a dedicated key `~/.ssh/kindle_ecdsa`. Its public key goes in `usbnet/etc/authorized_keys` on the Kindle.
- Defaults kept: `USE_WIFI="false"`, no `auto` file (the Kindle starts as a USB drive)
- Use: unplug, type `;un` in the search bar, plug in. The Mac sees a network adapter called "RNDIS/Ethernet Gadget".
- Mac, once: `networksetup -setmanual "RNDIS/Ethernet Gadget" 192.168.15.201 255.255.255.0`
- Connect with `ssh kindle`. The `~/.ssh/config` entry points to `root@192.168.15.244` with the key.
- Back to USB drive mode: unplug, type `;un` again (or restart)
- Second backup over SSH: `~/kindle-backups/2026-12-02-post-jailbreak-system/` with `var-local.tar` and raw images of `mmcblk0p1`–`p3`, the boot areas and the first 16 MB of the disk

### Step 6: Dictionaries
- Download links come from KOReader's own list (`koreader/frontend/ui/data/dictionaries*.lua`):
  - Wiktionary English–English: https://github.com/xxyzz/wiktionary_stardict/releases/latest/download/en-en.tar.zst
  - Wiktionary English–German: https://github.com/xxyzz/wiktionary_stardict/releases/latest/download/en-de.tar.zst
  - WikDict English–German: https://download.wikdict.com/dictionaries/stardict/wikdict-en-de.zip
- Unpack each into its own folder under `koreader/data/dict/` on the Kindle (about 170 MB in total)
- Copy over SSH without macOS `._` files: `COPYFILE_DISABLE=1 tar -cf - . | ssh kindle 'tar -xf - -C /mnt/us/koreader/data/dict'`
- In KOReader: long-press a word, swipe in the popup to switch dictionaries. Order: 🔍 → Dictionary settings.

### Step 7: Open books in KOReader by default
The stock UI can't change its default reader, so there are two helpers:
- **Library shortcut:** [`kindle-files/documents/KOReader.sh`](kindle-files/documents/KOReader.sh) goes into `documents/`. WinterBreak's shell integration shows it as a "KOReader" book that starts KOReader.
- **Autostart at boot:** [`kindle-files/etc-upstart/koreader-autostart.conf`](kindle-files/etc-upstart/koreader-autostart.conf) goes into `/etc/upstart/`. It starts KOReader 20 s after the stock UI is ready.
  - Install over SSH: `mount -o remount,rw /`, copy the file, `mount -o remount,ro /`. On this Kindle `mntroot ro` wrongly reports "nothing to be done" because of the chroot mounts, so use `mount` directly.
  - Turn off without SSH: create an empty file `koreader/NO_AUTOSTART` on the USB drive
  - Remove: delete the `.conf` file over SSH
- Books from Amazon (KFX/DRM) still only open in the stock reader
- **KOReader can't open AZW3/KF8 files at all, DRM or not.** It only reads the older AZW/MOBI 7. Use EPUBs instead: see [Step 9](#step-9-books-and-dictionaries-from-dropbox).

### Step 8: Weather screensaver
- [`weather/render.py`](weather/render.py) draws a 758×1024 grayscale PNG:
  - all text in German
  - current conditions, the next 16 hours, the next days
  - official DWD warnings, with frost, ice and slippery roads (Glätte, Glatteis) shown in a black box
  - an own rough estimate of slippery roads from ground temperature and precipitation, clearly labelled as such
- Data: [Open-Meteo](https://open-meteo.com) for the forecast, [Bright Sky](https://brightsky.dev) for DWD warnings. Neither needs an API key.
- Location: Haar (48.1086, 11.7317). Change it with the `WEATHER_PLACE`, `WEATHER_LAT` and `WEATHER_LON` variables.
- [`.github/workflows/weather.yml`](.github/workflows/weather.yml) renders the image every hour and publishes it with GitHub Pages at `https://<user>.github.io/<repo>/weather.png`, or under your custom domain if your GitHub account has one (here `https://www.hohenegger.eu/kindle-pw2/weather.png`). `URL` in `weather/config` on the Kindle must point to it
- **GitHub's own schedule is unreliable here:** in the first 36 hours it fired 0 times (the repo was created during a GitHub Actions outage on 2026-12-02), and later only about 2 of every 30 slots. So it is only a fallback.
- **Main trigger: the Kindle itself.** Before downloading, it reads `stamp.txt` (the render time, published next to the image). If the image is older than `FRESH_MIN` (25 min), it starts the workflow through GitHub's API and waits up to 2.5 minutes for the new image. This needs `GITHUB_TOKEN` in `weather/config` on the Kindle: a fine-grained token limited to this repo with "Actions: Read and write". **Never commit it.** Without a token, the Kindle simply downloads whatever is there.
- **Warning:** if the image is older than `STALE_MIN` (120 min), the status line says "Wetter veraltet (Stand 03.12. 16:20)".
- Test locally: `pip install pillow && python weather/render.py weather.png`
- **Kindle side:** [`kindle-files/weather/weather.sh`](kindle-files/weather/weather.sh), `udhcpc.sh` and `config` go into `weather/` on the USB drive, and [`kindle-files/etc-upstart/weather-screensaver.conf`](kindle-files/etc-upstart/weather-screensaver.conf) into `/etc/upstart/`
  - Listens for power events (`lipc-wait-event`). When the Kindle goes to sleep, it draws `weather.png` over the stock sleep screen with `eips`.
  - Before deep sleep it sets an RTC wake-up (`rtcWakeup`). On wake-up it waits for Wi-Fi, downloads the image, redraws it, and lets the Kindle sleep again.
  - It doesn't wake up in Airplane mode or during quiet hours
  - After a timed wake-up the refresh runs in the background, and the script answers each `readyToSuspend` with `deferSuspend` (as an integer, `lipc-set-prop -i`) until it's done. `deferSuspend` is rejected in the screensaver state, which is why this can't be done up front.
  - `rtcWakeup` has to be set again on **every** `readyToSuspend`. Otherwise powerd replaces it with its own alarm (about 24 h) at the moment of suspend.
  - While the Kindle sleeps, its Wi-Fi daemon won't connect (`ensureConnection` and `wifid enable` are ignored). So the script connects by hand: `wpa_cli reconnect`, then `busybox udhcpc` with [`udhcpc.sh`](kindle-files/weather/udhcpc.sh), which also sets the default route that the stock DHCP script leaves out. After the download it undoes all of this (`wpa_cli disconnect`), and the stock Wi-Fi reconnects normally when the Kindle wakes.
  - Measured: Wi-Fi after 1 s, the whole refresh about 3 s
  - A status line at the bottom ("Abgerufen 19:42 Uhr · Akku 91 %") is drawn on the Kindle with FBInk. It shows when the image was last downloaded and the battery level, which helps when choosing the interval.
  - Log: `weather/weather.log` on the USB drive
- **Changing the frequency:** edit [`weather/config`](kindle-files/weather/config) on the USB drive. It takes effect the next time the Kindle goes to sleep, no restart needed.
  - `INTERVAL_MIN`: minutes between wake-ups (default 180). Lower means fresher weather and more battery use. `0` means never wake up; the image is then only refreshed when the Kindle goes to sleep.
  - `QUIET_FROM` / `QUIET_TO`: no wake-ups during these hours (default 23–5)
  - `URL`: the image to show
- **Turn off:** create `weather/DISABLED` (an empty file over USB, or a folder made in KOReader's file browser, no USB needed) and restart. **Remove completely:** delete the `.conf` file over SSH.
- **Boot job:** runs a copy of the script from `/var/tmp`, so USB drive mode can still unmount the userstore. After a USB session it waits for `/mnt/us` to come back.

### Step 9: Books and dictionaries from Dropbox
**This is the normal way new books get onto the Kindle.** Send to Kindle converts EPUBs to AZW3/KF8, which KOReader can't open, so it isn't used any more. Books from Dropbox stay EPUB.
- **Old books:** the 62 DRM-free `.azw3` books that were already on the Kindle were converted once with Calibre and put into Dropbox (2026-12-02). New books don't need converting.
- **Reading progress carried over** (2026-12-04): the stock reader keeps the progress of each book in percent in `/var/local/cc.db` (table `Entries`, columns `p_location` and `p_percentFinished`). For each converted book without KOReader progress, a `<book>.sdr/metadata.epub.lua` with `last_percent` was written; KOReader opens the EPUB at that percentage. That's approximate: exact positions can't be translated between the formats. Then the `.azw3` and its stock `.sdr` were deleted (62 books, progress for 31).
- **Dropbox app:** create one at https://www.dropbox.com/developers/apps with **Scoped access → App folder** and the permissions `files.metadata.read` and `files.content.read`. The Kindle can then only read `Dropbox/Apps/<app name>/`.
- **Login:** PKCE, so only the app key is needed and no app secret. Open `https://www.dropbox.com/oauth2/authorize?client_id=<APP_KEY>&response_type=code&token_access_type=offline&code_challenge=<S256 challenge>&code_challenge_method=S256`, then exchange the code at `https://api.dropboxapi.com/oauth2/token` together with `code_verifier` for a refresh token.
- **On the Kindle:** [`kindle-files/dropbox/sync.sh`](kindle-files/dropbox/sync.sh) goes into `dropbox/`, together with a `dropbox/config` holding `APP_KEY` and `REFRESH_TOKEN` (see [`config.example`](kindle-files/dropbox/config.example)). **That file is private and is never committed.** It needs `jq` from USBNetwork.
- **Where things go:**
  - books (`epub pdf mobi azw fb2 txt cbz djvu`) → straight into `documents/`, next to the other books. Dropbox subfolders are kept (`Series/Volume 1.epub` → `documents/Series/Volume 1.epub`). The stock UI on the PW2 ignores EPUBs, so there are no duplicates there.
  - if `documents/` already has a different file with the same name that didn't come from the sync, it's **skipped and never overwritten**
  - everything under `Wörterbücher/` (or `dictionaries/`) → `koreader/data/dict/`. `.zip`, `.tar.gz`, `.tgz` and `.tar.bz2` are unpacked into their own folder, once per version. KOReader loads new dictionaries the next time it starts.
- **When it syncs:**
  - automatically with every weather refresh, i.e. after each timed wake-up and whenever the Kindle goes to sleep with Wi-Fi on
  - manually with the library entry "Dropbox Sync" ([`Dropbox-Sync.sh`](kindle-files/documents/Dropbox-Sync.sh)), which shows the result at the bottom of the screen
- **Timed wake-ups** run a quick sync: books only, at most 2 minutes, so the Kindle doesn't stay awake for long. Dictionaries are synced when the Kindle goes to sleep with Wi-Fi on, or with "Dropbox Sync".
- **File names** are made safe for the Kindle's FAT drive (`: * ? " < > |` become `_`).
- **Books** are only added or updated, never deleted. **Dictionaries are mirrored:** what the sync installed is updated when it changes in Dropbox (detected by Dropbox's `rev`) and removed when it disappears from Dropbox. Other dictionaries are never touched. Log: `dropbox/sync.log`
- **Generating your own dictionaries:** folder layout, sync rules and the StarDict format KOReader expects are in [docs/DICTIONARIES.md](docs/DICTIONARIES.md)

### Step 10: Character dictionaries and tappable names
**Step-by-step guide, with the rules for spoiler-free descriptions: [docs/CHARACTER-DICTIONARIES.md](docs/CHARACTER-DICTIONARIES.md).**

For a book, a list of characters (name, spelling variants, short description) becomes both a KOReader dictionary and, optionally, links in the book itself:
- [`tools/find_characters.py`](tools/find_characters.py) lists name candidates in an EPUB, with the passages where each one is introduced.
- [`tools/dropbox_upload.py`](tools/dropbox_upload.py) uploads files or folders from the Mac into the Dropbox app folder.
- [`tools/make_stardict.py`](tools/make_stardict.py) `entries.json out_dir basename "Bookname" en-en` builds a StarDict dictionary with HTML entries. Every variant, plus its possessive (`Fischig's`, `Fischig’s`), is a synonym, so a long-press on any form finds the entry.
- [`tools/link_names.py`](tools/link_names.py) `in.epub entries.json out.epub` turns every occurrence of a name in the text into a link to a short entry in an appended, non-linear `characters.xhtml`.
  - The links are footnote references (`epub:type="noteref"` → `epub:type="footnote"`), so KOReader shows the entry as a **popup**.
  - The links look like normal text.
  - Headings and existing links are left alone.
- **Shared names** (e.g. a surname used by father and daughter) go into `"ambiguous"`; `"switch_at"` fixes the meaning from a given spine position on.
- **KOReader setting:** tap the top edge → ⚙ → **Links → "Show footnotes in popup"** must be on (it's off by default). Otherwise a tap jumps to the appendix.
- **Delivery:** upload the dictionary folder to `Wörterbücher/` and the linked EPUB to the Dropbox app folder; the Kindle sync does the rest. Re-uploading a book under the same name keeps its KOReader reading progress (same file name, same `.sdr`), although the exact position may shift slightly.
- **Writing descriptions without spoilers:** take looks and role only from the passage where a character is introduced, and leave out anything that changes later.
- **Mac-side uploads** need a second Dropbox token with `files.content.write`. It stays on the Mac (`~/.config/kindle-dropbox/`); the Kindle keeps its read-only token.
- The character data itself stays out of the repo (`work/`), because it's derived from the book.

### Step 11: Library cleanup (2026-12-04)
A one-off tidy-up of the books that were already on the Kindle. The scripts and logs live in `work/` and `dropbox/*.log` on the Kindle, because they contain book names.
- **Converted `.azw3` removed:** the 62 DRM-free `.azw3` (plus one more found later) were deleted once their EPUBs had arrived from Dropbox. Stock-reader progress was carried over to KOReader (see Step 9). Only the Java EE handbook (DRM) is left as `.azw3`.
- **Duplicates removed** (28 files):
  - **rule:** keep the copy with reading progress; if equal, keep the EPUB
  - Horus Heresy 06–24 kept as EPUB, with the AZW progress carried over and finished books marked as finished
  - three copies of *Vulkan Lives* reduced to one
  - *Sword & Sorcery* kept as AZW instead of MOBI or PDF
  - samples deleted where the full book exists
- **All samples deleted** (58 files and 14 leftover `.sdr` folders); they can be downloaded again from the Amazon account.
- **KFX not converted:** all 47 were DRM-encrypted (`DRMION` header). They stay readable in the stock reader only.
- **Clean file names** (KOReader shows file names):
  - the title from the book's metadata; if that is junk, the file name without the `OceanofPDF` prefix, Amazon keys or underscores
  - `:` becomes ` -`, because FAT doesn't allow it
  - a series keeps its number in front, e.g. `Horus Heresy 06 - Descent of Angels.epub`
- **Renaming without losing progress:**
  - **KOReader:** rename the book's `.sdr` folder with it, and replace the old path in `koreader/settings.reader.lua` and `koreader/history.lua` (while KOReader is closed)
  - **Stock-reader progress** doesn't survive a rename, so it was written into KOReader's `metadata.<ext>.lua` first
- **Books that came through Dropbox** were renamed in Dropbox, not on the device. They were uploaded under the new name, with title and author fixed inside the EPUB (`ebook-meta -t … -a …`, so KOReader's detailed and cover views show them correctly), and the old name was deleted. On the Kindle, the old file and its `state.tsv` line were removed and the `.sdr` folder renamed before syncing. Otherwise the sync would download the old name again.

**Naming new books:** put them into Dropbox already with a clean name, `Title.epub`, or `Series NN - Title.epub` for a series.

### Step 12: KOReader reading style
These are the reading preferences (2026-12-05, "much better" than the defaults). They aim for the look of the Kindle's own reader.

| Setting | Value | KOReader default | Key in `koreader/settings.reader.lua` |
|---|---|---|---|
| Font | **Bookerly** (the Kindle's own font) | Noto Serif | `["cre_font"] = "Bookerly"` |
| Line spacing | **115 %** | 100 % | `["copt_line_spacing"] = 115` |
| Word spacing | **large** | medium | `["copt_word_spacing"] = { [1] = 100, [2] = 90 }` |
| Kerning | **best** | – | `["copt_font_kerning"] = 3` |
| Progress bar in the status bar | **off** (page number and time stay) | on | `["disable_progress_bar"] = true` inside `["footer"]` |

- **Font source:** KOReader's Kindle launcher already includes the system fonts (`EXT_FONT_DIR` in `koreader.sh` contains `/usr/java/lib/fonts`). Bookerly, Caecilia, Baskerville and Palatino are available without copying anything. Extra fonts can go into `fonts/` on the USB drive (`/mnt/us/fonts`).
- **Changing it on the device:** tap the bottom edge, then **Aa** (font, size, line spacing, word spacing, margins); long-press a value and choose "Set as default" to keep it for all books. The status bar is under the top menu → ⚙ → **Status bar**.
- **Per-book overrides:** a book that was already opened keeps its own values in `<book>.sdr/metadata.<ext>.lua` (`font_face`, `copt_line_spacing`, `copt_word_spacing`, …), which win over the defaults. When changing the defaults by file, update or remove those keys in the books that have them: `grep -l copt_line_spacing /mnt/us/documents/*.sdr/metadata.*.lua`.
- **Editing the files over SSH:**
  - only while KOReader is closed (`ps w | grep reader.lua`); it rewrites its settings on exit
  - make a backup first
  - check each edited file with KOReader's own LuaJIT before putting it in place, because a broken `settings.reader.lua` stops KOReader from starting:
    `cd /mnt/us/koreader && ./luajit -e 'assert(type(assert(loadfile("/tmp/settings.reader.lua"))())=="table")'`
- The backups from 2026-12-05 are in `dropbox/style-backup/` on the Kindle.

### Later
- Calendar via an ICS link on the screensaver

## Automation

A shell script on the Mac should handle the computer side of each stage:

- Download all required files (WinterBreak, MRPI, KUAL, KOReader) and record versions and SHA-256 checksums
- Extract them into a working folder (`work/<component>/`), never directly onto the Kindle
- Wait for the Kindle to be mounted at `/Volumes/Kindle`
- Save a list of the Kindle's files before and after each copy to `work/manifests/`
- Copy files, including hidden folders like `.active_content_sandbox` (`cp -R source/. /Volumes/Kindle/`)
- Remove stray `.bin` files where required
- Run `dot_clean` on the copied folders and delete `._*` files from the Kindle root. `dot_clean` on the whole volume fails on the protected `.Spotlight-V100` folder, which is harmless.
- Compare the copied files with the source (`diff -rq`)
- `cd` out of the volume, eject the Kindle and print the next manual step

Once USBNetwork/SSH is set up, most further work can be scripted from the Mac.

## Manual steps on the Kindle

These can't be automated before the jailbreak, so they're done by hand. Always eject the Kindle on the Mac before unplugging it, and check that the cable is fully in when reconnecting.

### Manual step 1: Airplane mode and restart
- Turn on **Airplane mode**
- Restart the Kindle
- Then connect it by USB so the Mac can copy the WinterBreak files

### Manual step 2: Run WinterBreak from the Kindle Store
- After the files are copied, eject the Kindle and unplug it
- Tap the **cart icon** to open the Kindle Store
- Choose **Yes** when asked to turn off Airplane mode
- When Mesquito loads, tap the **WinterBreak** icon
- Wait about 30 seconds: text should appear and the interface restarts. If not, repeat from Manual step 1.

### Manual step 3: Open KUAL
- After MRPI and KUAL are copied, eject the Kindle and unplug it
- Turn on **Airplane mode**
- Search for `KUAL` in the home screen search bar, or open the library, filter by **Downloaded** and sort by **Recent**
- Tap **KUAL**. A menu with entries such as **Helper** and **MR Installer** should open.
- If KUAL doesn't appear, restart the Kindle so it re-indexes the library

### Manual step 4: Launch KOReader
- After KOReader is copied, eject the Kindle and unplug it
- Open **KUAL**, tap **KOReader**, then **Start KOReader**
- The first start takes 10–30 seconds and opens KOReader's Quickstart Guide. Tap the top edge, then the folder icon, to get to the file browser.
- Exit through the top menu: **☰ → Exit → Exit** to return to the stock Kindle UI

### Manual step 5: Check the Store and Send to Kindle
- Turn off **Airplane mode**
- Tap the **cart icon**: the normal Amazon Store should load
- Send a test document to the Kindle email address and check that it arrives and opens in the stock reader (**Settings → ⋮ → Sync Your Kindle** if needed)

## Repository layout

| Path | What it is | Where it goes on the Kindle |
|---|---|---|
| `kindle-files/documents/KOReader.sh` | library shortcut that starts KOReader | `documents/` |
| `kindle-files/documents/Dropbox-Sync.sh` | library shortcut that runs the Dropbox sync | `documents/` |
| `kindle-files/etc-upstart/koreader-autostart.conf` | boot job: KOReader once per boot | `/etc/upstart/` (system partition, over SSH) |
| `kindle-files/etc-upstart/weather-screensaver.conf` | boot job: weather screensaver | `/etc/upstart/` (system partition, over SSH) |
| `kindle-files/weather/weather.sh`, `udhcpc.sh`, `config` | weather screensaver script, DHCP hook, settings | `weather/` |
| `kindle-files/dropbox/sync.sh`, `config.example` | Dropbox sync script, settings template | `dropbox/` (the real `config` holds the token and is never committed) |
| `weather/render.py`, `weather/fonts/` | renders the weather image (runs on GitHub Actions) | – |
| `.github/workflows/weather.yml` | hourly render + GitHub Pages deploy | – |
| `docs/DICTIONARIES.md` | folder layout and StarDict format for generated dictionaries | – |
| `tools/find_characters.py`, `tools/make_stardict.py`, `tools/link_names.py`, `tools/dropbox_upload.py` | character dictionaries: find names, build the dictionary, optional tappable names, upload to Dropbox | – |
| `docs/CHARACTER-DICTIONARIES.md` | how to create a character dictionary for a book | – |
| `work/` (ignored) | downloads, extracted packages, file lists of the Kindle | – |

## Day-to-day use

| Task | How |
|---|---|
| Reading style (font, spacing) | Bookerly, 115 % line spacing, large word spacing, no progress bar. See [Step 12](#step-12-koreader-reading-style). Tap the bottom edge → **Aa** to adjust. |
| Read EPUBs | Put them into the Dropbox app folder. They show up in KOReader after the next sync (every 3 h, when the Kindle goes to sleep with Wi-Fi on, or "Dropbox Sync" in the library). |
| Add or update dictionaries | Put them into `Wörterbücher/` in the Dropbox app folder, sync, restart KOReader. See [docs/DICTIONARIES.md](docs/DICTIONARIES.md). |
| Character dictionary for a new book | See [docs/CHARACTER-DICTIONARIES.md](docs/CHARACTER-DICTIONARIES.md) |
| New books | EPUB into the Dropbox app folder with a clean name (`Title.epub`, `Series NN - Title.epub`); no email to Amazon, no converting |
| Old Send to Kindle documents keep coming back | They are stored in your Amazon account. Delete them on amazon.de under **Manage Content & Devices → Documents**. |
| Amazon purchases | Read them in the stock reader. KOReader can't open AZW3/KFX. |
| Change the weather refresh interval | Edit `INTERVAL_MIN` (and the quiet hours) in `weather/config` on the USB drive. It applies the next time the Kindle goes to sleep. |
| Turn off the weather screensaver | Create `weather/DISABLED` (file or folder), restart |
| Stop KOReader from starting at boot | Create `koreader/NO_AUTOSTART`, restart |
| Copy files (USB drive mode) | Plug in; the Kindle shows up as a drive. Eject before unplugging. |
| SSH | Unplug, type `;un` in the search bar, plug in, `ssh kindle`. Back to USB drive mode: unplug, `;un` again (or restart). |
| Logs | `weather/weather.log` (status line, battery level per refresh), `dropbox/sync.log` |
| Deploy changed scripts from this repo | `weather/` and `dropbox/` files over USB drive mode. The `/etc/upstart/*.conf` files only over SSH: `mount -o remount,rw /`, copy, `mount -o remount,ro /`, then `initctl restart weather-screensaver` (PATH needs `/sbin`). |

## Reviews

The setup was reviewed twice by a second model (Claude Fable) as a read-only code review, and all findings were fixed:
- **Round 1:** manual wake-ups started a refresh and dropped Wi-Fi; the warning box could push the forecast off the screen; missing values crashed the renderer; incomplete Wi-Fi teardown; wake-ups in Airplane mode; leading zeros in the config; missing rollback steps for system changes.
- **Round 2:** the timed refresh skipped drawing and Wi-Fi teardown in the `readyToSuspend` state; dictionary mirroring could delete outside its own files (nameless archives, name clashes); file names not FAT-safe; decomposed umlauts in the folder name; long dictionary downloads during timed wake-ups; `.lua` dictionary hooks running as root.

## Lessons learned

Things found out along the way, most of them by testing on this PW2 (firmware 5.12.2.2).

### Kindle file formats and KOReader

| Extension | What it is | Stock reader | KOReader |
|---|---|---|---|
| `.azw` | old Kindle format (MOBI 7 / KF7), DRM possible | ✅ | ✅ if DRM-free |
| `.mobi` | MOBI 7 | ✅ | ✅ if DRM-free |
| `.azw3` | KF8: HTML/CSS like EPUB, in a MOBI container | ✅ | ❌ **never, DRM-free or not** |
| `.kfx` | Amazon's newest format (purchases, samples) | ✅ | ❌ |
| `.pobi` | old periodicals | ✅ | ❌ |
| `.epub` | standard e-book | ❌ (the PW2 stock UI ignores it) | ✅ |

- KOReader (here v2026.07.1) registers only `azw` and `mobi` from the Kindle family. `azw3` appears nowhere in its code (`frontend/document/credocument.lua`). Its file browser **silently hides** unsupported files, so `.azw3`, `.kfx` and `.pobi` books simply don't appear and its file search doesn't find them.
- **Send to Kindle converts EPUBs** you email into Amazon's format. On this device they arrive as `<title>_<32-char key>.azw3` (KF8). KOReader can't open them, which is why books for KOReader come from Dropbox (Step 9).
- **Renaming `.azw3` to `.azw` only helps with "combo" files** that also contain an old MOBI 7 part. All 64 `.azw3` files here are pure KF8.
- **Converting** a DRM-free `.azw3` to EPUB works with Calibre: `ebook-convert book.azw3 book.epub`. That was only needed once, for the books already on the Kindle. New books arrive as EPUB via Dropbox.
- **Quick checks without extra tools** (PalmDB/MOBI header):
  - The offset of the first record is at byte 78 (big-endian `uint32`).
  - **DRM:** in that record, bytes 12–13 are the encryption type (`0` = none).
  - **Version:** at record offset `16 + 0x14` the MOBI header holds the file version: `6` means a combo file with a MOBI 7 part, `8` means KF8 only.
  - Result here: 63 of 64 `.azw3` files are DRM-free. The one with DRM is an Amazon purchase.
- **KFX books are DRM-encrypted** (file starts with `\xeaDRMION\xee`; a DRM-free KFX would start with `CONT`). That applies to samples too. They can't be converted without removing DRM.
- **Send to Kindle documents live on in the Amazon cloud:** a deleted personal document can be downloaded again by the stock UI (it happened with an `.azw3` a few hours after deleting it). Remove them in the Amazon account to get rid of them for good.
- **Amazon file names:** `_<ASIN>` (a 10-character Amazon ID starting with `B0`) marks a purchase, `_sample` a sample, `-cdeKey_…` or a trailing 32-character key a personal document. Each book has a `.sdr` folder next to it holding reading position and highlights.

### Kindle system (firmware 5.12.2.2)
- **lipc integer properties need `-i`:** `lipc-set-prop -i com.lab126.powerd rtcWakeup 600`, `deferSuspend`, `wifid enable`. Without it the call silently fails, and syslog shows "Property found but with a differnt type".
- **`mntroot ro` misreports the state.** The chroot mounts of `/dev/root` contain "ro", so it reports "nothing to be done" and leaves `/` writable. Use `mount -o remount,rw /` and `mount -o remount,ro /` directly.
- **Over SSH, `PATH` is only `/usr/bin:/bin`.** `initctl`, `eips` and `mntroot` live in `/sbin` and `/usr/sbin`.
- **Upstart jobs** go into `/etc/upstart/*.conf` with `start on framework_ready`. `initctl start|restart|status <job>`
- **powerd sleep cycle:**
  - `goingToScreenSaver` → `readyToSuspend` (repeats about every 5 s) → suspend
  - waking: `wakeupFromSuspend`; leaving the screensaver: `outOfScreenSaver`
  - A power-button wake sends `wakeupFromSuspend` too, so check `lipc-get-prop com.lab126.powerd state` (`screenSaver` or `active`).
  - While a timed refresh runs, the state is often already `readyToSuspend`, not `screenSaver`. A check for "still asleep" has to accept both, or the image is never drawn and Wi-Fi is never torn down.
- **`rtcWakeup` must be set again on every `readyToSuspend`.** At the moment of suspend powerd sets its own alarm (about 24 h) and replaces an older value (syslog: "setting rtc wakeup time: secs = 85796").
- **`deferSuspend` only works in the `readyToSuspend` state.** In `screenSaver` it fails with `lipcPropErrInvalidState`.
- **Wi-Fi while asleep:** after an RTC wake-up, wifid stays at `cmState=NA` and ignores `ensureConnection` and `wifid enable`. Doing it by hand works:
  - `wpa_cli -i wlan0 reconnect` (associated in about 1 s)
  - `busybox udhcpc` with your own hook script, because the stock `/usr/share/udhcpc/default.script` doesn't set a default route in this state
  - after the download: `wpa_cli disconnect`. Normal Wi-Fi comes back on the next real wake.
- **`/var/log/messages` rotates after a few hundred lines,** so read it right after a test
- **Drawing:** `eips -f -g image.png` (full refresh) and FBInk for text (`fbink -q -m -y -2 "…"`). Both are present after the jailbreak (`/mnt/us/libkh/bin/fbink`).
- **Tools after USBNetwork:** `curl` with TLS 1.2 (HTTPS to GitHub Pages and Dropbox works), and `jq` in `/mnt/us/usbnet/bin/`
- **Reading the stock library database** (`/var/local/cc.db`) while the UI is running can fail with "database is locked", especially right after deleting books (the UI re-indexes). Read everything first, then delete, or use a copy from the backup.
- **Umlauts in file names:** files copied to the Mac (rsync/APFS) may carry decomposed umlauts (NFD), while the Kindle stores composed ones (NFC). Normalise to NFC (`unicodedata.normalize`) before matching names on the device.
- **A `.sdr` folder next to a book can be the stock reader's** (`.azw3f`/`.azw3r` files) or KOReader's (`metadata.<ext>.lua`). If an EPUB has the same base name as the old `.azw3`, both share the folder name, so check for `metadata.epub.lua` itself.
- **USB problems** were twice a cable that wasn't fully plugged in. macOS keeps the "RNDIS/Ethernet Gadget" network service even when no Kindle is connected, so check with `system_profiler SPUSBDataType` instead.

### Tools and sources
- **kindlemodding.org** has reorganised its pages. Hotfix and KUAL/MRPI are now under `/jailbreaking/Legacy/…`, and the MRPI `.zip` link is dead (use `https://fw.notmarek.com/khf/`).
- **WinterBreak** downloads `jb.sh` from kindlemodding.org while it runs, which is why it needs Wi-Fi. It installs the hotfix itself.
- **kindle-usbnetlite** needs firmware 5.16.3 or newer, so not the PW2. NiLuJe's USBNetwork 0.22.N works.
- **GitHub:**
  - Pages: the `github-pages` environment needs `main` as an allowed deployment branch.
  - The third-party action `gautamkrishnar/keepalive-workflow` is blocked by GitHub ("Repository access blocked"). Re-enabling the workflow with `gh api` does the same job.
  - Scheduled runs start late or are skipped at first on new repos.
- **zsh gotcha:** never call a shell variable `path` in a zsh loop on the Mac. It is tied to `$PATH`, so every command after it is "not found".
- **Dropbox:** with an *App folder* app and PKCE, the device only needs the app key and a refresh token; no app secret is stored anywhere.

## Notes and risks

- Jailbreaking carries a small risk of bricking the device
- PW2 hardware is slow: reading is fine, heavy plugins and on-device rendering are not
- Books sent via Send to Kindle arrive in Amazon's format (KFX) and only open in the stock reader. Use original EPUBs for KOReader. Older DRM-free `.azw` and `.azw3` files also open in KOReader.
- Calendar polling uses Wi-Fi, so refresh every few hours to save battery
- Possible future upgrade: Kindle Paperwhite 2024 (12th gen), which is currently jailbreakable. Support for the 2026 model is unconfirmed.

## Help

- Kindle Modding Wiki: https://kindlemodding.org/
- Discord: https://discord.kindlemodding.org/
- MobileRead Kindle Developer's Corner: https://www.mobileread.com/forums/
