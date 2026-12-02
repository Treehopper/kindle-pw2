#!/bin/sh
# Dropbox -> Kindle sync for KOReader books and dictionaries (see README step 9 and docs/DICTIONARIES.md).
# - Books (epub, pdf, ...) from the Dropbox app folder go straight into documents/ (subfolders kept).
#   They are only ever added or updated, never deleted, and never overwrite a book that didn't come from here.
# - Everything under Wörterbücher/ (or dictionaries/) goes to koreader/data/dict/ and is MIRRORED:
#   what this script installed is updated when it changes in Dropbox and removed when it disappears.
#   Dictionaries installed any other way are never touched; name clashes with them are skipped.
#   .zip/.tar.gz/.tgz/.tar.bz2 archives are unpacked into dict/<archive name>/.
# Changes are detected by Dropbox's file revision (rev), not by size.
# Settings and token: dropbox/config on the USB drive (private, not in the repo).
# Usage: sync.sh [--quiet] [--quick]
#   --quiet  don't show the result on screen
#   --quick  books only and at most QUICK_MAX_SEC seconds (used on timed wake-ups)

DIR=${DROPBOX_DIR:-/mnt/us/dropbox}
DEST=${DROPBOX_DEST:-/mnt/us/documents}
DICT=${DROPBOX_DICT:-/mnt/us/koreader/data/dict}
CACHE=$DIR/cache
STATE=$DIR/state.tsv   # kind<TAB>rev<TAB>local target   (kind: book | dictfile | dictarchive)
EXTS="epub pdf mobi azw fb2 txt cbz djvu"
ALLOW_LUA=0            # dictionary .lua files run as root inside KOReader: only sync them if set to 1
QUICK_MAX_SEC=120
LOG=$DIR/sync.log
LOCK=/tmp/dropbox-sync.lock.d
JQ=${JQ:-/mnt/us/usbnet/bin/jq}
FBINK=/mnt/us/libkh/bin/fbink
[ -f "$DIR/config" ] && . "$DIR/config"
QUIET=0; QUICK=0
for a in "$@"; do case "$a" in --quiet) QUIET=1 ;; --quick) QUICK=1 ;; esac; done
TAB=$(printf '\t')
START=$(date +%s)

log() {
	[ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 50000 ] && mv -f "$LOG" "$LOG.old"
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}
say() {
	log "$*"
	[ $QUIET -eq 1 ] && return
	[ -x "$FBINK" ] && "$FBINK" -q -m -y -3 "$*" >/dev/null 2>&1
}

# only one sync at a time: mkdir is atomic. A lock older than 2 hours is considered stale.
if ! mkdir "$LOCK" 2>/dev/null; then
	if [ $(( $(date +%s) - $(date -r "$LOCK" +%s 2>/dev/null || echo 0) )) -lt 7200 ]; then
		log "already running"; exit 0
	fi
	rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null || exit 0
fi
trap 'rm -rf "$LOCK" /tmp/dbx.$$.*' EXIT

[ -n "$APP_KEY" ] && [ -n "$REFRESH_TOKEN" ] || { say "Dropbox: nicht eingerichtet"; exit 1; }
[ -x "$JQ" ] || { say "Dropbox: jq fehlt"; exit 1; }

# the refresh token goes in via stdin, so it never shows up in the process list
TOKEN=$(printf 'grant_type=refresh_token&refresh_token=%s&client_id=%s' "$REFRESH_TOKEN" "$APP_KEY" |
	curl -fsS -m 30 https://api.dropboxapi.com/oauth2/token -d @- 2>>"$LOG" |
	"$JQ" -r '.access_token // empty')
[ -n "$TOKEN" ] || { say "Dropbox: keine Verbindung"; exit 1; }

api() { # api <endpoint> <json body>
	curl -fsS -m 60 -X POST "https://api.dropboxapi.com/2/$1" \
		-H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -d "$2" 2>>"$LOG"
}

# list all files (recursive, with paging) as: id<TAB>size<TAB>rev<TAB>path<TAB>lowercase path
# (@tsv escapes tabs, newlines and backslashes inside names)
LIST=/tmp/dbx.$$.list
: > "$LIST"
listed=0
page=$(api files/list_folder '{"path":"","recursive":true}') || { say "Dropbox: Fehler beim Auflisten"; exit 1; }
while :; do
	echo "$page" | "$JQ" -r '.entries[] | select(.[".tag"]=="file") | [.id, (.size|tostring), .rev, .path_display, .path_lower] | @tsv' >> "$LIST" || break
	if [ "$(echo "$page" | "$JQ" -r '.has_more')" != "true" ]; then listed=1; break; fi
	cursor=$(echo "$page" | "$JQ" -r '.cursor')
	page=$(api files/list_folder/continue "{\"cursor\":\"$cursor\"}") || break
done

fetch() { # fetch <id> <size> <target file>
	mkdir -p "$(dirname "$3")" || return 1
	if curl -fsS -m 600 -X POST https://content.dropboxapi.com/2/files/download \
		-H "Authorization: Bearer $TOKEN" -H "Dropbox-API-Arg: {\"path\":\"$1\"}" \
		-o "$3.part" 2>>"$LOG" && [ "$(wc -c < "$3.part")" -eq "$2" ]; then
		mv -f "$3.part" "$3"; return 0
	fi
	rm -f "$3.part"; return 1
}

unpack() { # unpack <archive> <type> <target dir>
	mkdir -p "$3" || return 1
	case "$2" in
		zip) unzip -o -q "$1" -d "$3" >>"$LOG" 2>&1 ;;
		tgz) tar -xzf "$1" -C "$3" >>"$LOG" 2>&1 ;;
		tbz) tar -xjf "$1" -C "$3" >>"$LOG" 2>&1 ;;
		*) return 1 ;;
	esac
}

# FAT (the Kindle's USB drive) rejects : * ? " < > | and trailing dots/spaces in names
fat_safe() { echo "$1" | sed 's/[:*?"<>|]/_/g; s|[. ]*/|/|g; s/[. ]*$//'; }

# rm -rf only strictly below $DICT, never $DICT itself, never with ".." in the path
safe_rm() {
	case "$1" in
		"$DICT"/?*) ;;
		*) log "refusing to delete $1"; return 1 ;;
	esac
	case "$1" in */../*|*/..) log "refusing to delete $1"; return 1 ;; esac
	rm -rf "$1"
}

[ -f "$STATE" ] || : > "$STATE"
# values go to awk via ENVIRON (awk -v would interpret backslashes)
state_rev() { T="$1" awk -F"$TAB" '$3==ENVIRON["T"] {print $2}' "$STATE" | tail -1; }
state_set() { # state_set <kind> <rev> <target>
	T="$3" awk -F"$TAB" '$3!=ENVIRON["T"]' "$STATE" > "$STATE.tmp"
	printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$STATE.tmp"
	mv -f "$STATE.tmp" "$STATE"
}
state_del() { T="$1" awk -F"$TAB" '$3!=ENVIRON["T"]' "$STATE" > "$STATE.tmp"; mv -f "$STATE.tmp" "$STATE"; }

SEEN=/tmp/dbx.$$.seen
: > "$SEEN"
new=0; dicts=0; removed=0; failed=0; skipped=0; deferred=0

while IFS="$TAB" read -r id size rev path lower; do
	[ -n "$id" ] || continue
	if [ $QUICK -eq 1 ] && [ $(( $(date +%s) - START )) -gt "$QUICK_MAX_SEC" ]; then
		deferred=$((deferred + 1)); continue
	fi
	case "$lower" in
	# w*rterb*cher also matches umlauts that macOS stored decomposed (NFD) and "woerterbuecher"
	/w*rterb*cher/*|/dictionaries/*)
		rel=$(fat_safe "${path#/*/}")
		base=$(basename "$rel"); lbase=$(echo "$base" | tr 'A-Z' 'a-z')
		type=""
		case "$lbase" in
			*.zip) type=zip; n=4 ;;
			*.tar.gz) type=tgz; n=7 ;;
			*.tgz) type=tgz; n=4 ;;
			*.tar.bz2) type=tbz; n=8 ;;
			*.lua) [ "$ALLOW_LUA" = "1" ] || { log "skipped $rel: .lua files need ALLOW_LUA=1"; continue; } ;;
		esac
		if [ -n "$type" ]; then
			name=$(echo "$base" | sed "s/.\{$n\}\$//")
			[ -n "$name" ] || { log "skipped $rel: archive without a name"; continue; }
			sub=$(dirname "$rel"); [ "$sub" = "." ] && sub="" || sub="$sub/"
			target="$DICT/$sub$name"
			echo "$target" >> "$SEEN"
			[ "$(state_rev "$target")" = "$rev" ] && [ -d "$target" ] && continue
			if [ -z "$(state_rev "$target")" ] && [ -e "$target" ]; then
				skipped=$((skipped + 1)); log "skipped $rel: $target exists and wasn't installed by the sync"; continue
			fi
			[ $QUICK -eq 1 ] && { deferred=$((deferred + 1)); continue; }
			cached="$CACHE/$base"
			if fetch "$id" "$size" "$cached" && unpack "$cached" "$type" "$target.new"; then
				# swap in the new version; the old one only goes once the new one is complete
				safe_rm "$target"
				mv "$target.new" "$target" && state_set dictarchive "$rev" "$target"
				dicts=$((dicts + 1)); log "dictionary unpacked: $rel -> $target"
			else
				safe_rm "$target.new"
				failed=$((failed + 1)); log "failed $rel (download or unpack)"
			fi
			rm -f "$cached"
		else
			target="$DICT/$rel"
			echo "$target" >> "$SEEN"
			[ "$(state_rev "$target")" = "$rev" ] && [ -f "$target" ] && continue
			if [ -z "$(state_rev "$target")" ] && [ -e "$target" ]; then
				skipped=$((skipped + 1)); log "skipped $rel: $target exists and wasn't installed by the sync"; continue
			fi
			[ $QUICK -eq 1 ] && { deferred=$((deferred + 1)); continue; }
			if fetch "$id" "$size" "$target"; then
				state_set dictfile "$rev" "$target"; dicts=$((dicts + 1)); log "dictionary file: $rel"
			else failed=$((failed + 1)); log "failed $rel"; fi
		fi
		;;
	*)
		ext=${lower##*.}
		case " $EXTS " in *" $ext "*) ;; *) continue ;; esac
		target="$DEST$(fat_safe "$path")"
		[ "$(state_rev "$target")" = "$rev" ] && [ -f "$target" ] && continue
		# a file of the same name that this script didn't install: identical size -> adopt it,
		# otherwise leave it alone (never overwrite the user's own books)
		if [ -z "$(state_rev "$target")" ] && [ -f "$target" ]; then
			if [ "$(wc -c < "$target")" -eq "$size" ]; then state_set book "$rev" "$target"
			else skipped=$((skipped + 1)); log "skipped $path: a different file with this name already exists"; fi
			continue
		fi
		if fetch "$id" "$size" "$target"; then
			state_set book "$rev" "$target"; new=$((new + 1)); log "downloaded $path"
		else failed=$((failed + 1)); log "failed $path"; fi
		;;
	esac
done < "$LIST"

# mirror dictionaries: remove what this script installed and is no longer in Dropbox
# (only after a complete listing and a full run, so a network error never deletes anything)
if [ $listed -eq 1 ] && [ $QUICK -eq 0 ]; then
	awk -F"$TAB" '$1=="dictfile" || $1=="dictarchive" {print $3}' "$STATE" | while IFS= read -r target; do
		grep -qxF "$target" "$SEEN" && continue
		safe_rm "$target" || continue
		state_del "$target"; log "dictionary removed: $target"
		d=$(dirname "$target")
		while [ "$d" != "$DICT" ] && rmdir "$d" 2>/dev/null; do d=$(dirname "$d"); done
		echo x >> /tmp/dbx.$$.removed
	done
	[ -f /tmp/dbx.$$.removed ] && removed=$(wc -l < /tmp/dbx.$$.removed | tr -d " ")
fi

[ $deferred -gt 0 ] && log "$deferred items left for the next full sync"
msg="Dropbox:"
[ $new -gt 0 ] && msg="$msg $new neue Bücher"
[ $dicts -gt 0 ] && msg="$msg $dicts Wörterbuch-Dateien neu"
[ "$removed" -gt 0 ] && msg="$msg $removed Wörterbuch-Dateien entfernt"
{ [ $dicts -gt 0 ] || [ "$removed" -gt 0 ]; } && msg="$msg (KOReader neu starten)"
[ $failed -gt 0 ] && msg="$msg $failed fehlgeschlagen"
[ $skipped -gt 0 ] && msg="$msg $skipped übersprungen"
[ "$msg" = "Dropbox:" ] && msg="Dropbox: nichts Neues"
say "$msg"
