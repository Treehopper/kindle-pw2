#!/bin/sh
# Dropbox -> Kindle sync for KOReader books and dictionaries (see README, step 9).
# - Books (epub, pdf, ...) from the Dropbox app folder go straight into documents/ (subfolders kept).
#   They are only ever added or updated, never deleted.
# - Everything under Wörterbücher/ (or dictionaries/) goes to koreader/data/dict/ and is MIRRORED:
#   files and archives this script installed are updated when they change in Dropbox and removed
#   when they disappear from Dropbox. Dictionaries installed any other way are never touched.
#   .zip/.tar.gz/.tgz/.tar.bz2 archives are unpacked into dict/<archive name>/.
# Changes are detected by Dropbox's file revision (rev), not by size.
# Settings and token: dropbox/config on the USB drive (private, not in the repo).
# Usage: sync.sh [--quiet]   (without --quiet it shows the result at the bottom of the screen)

DIR=${DROPBOX_DIR:-/mnt/us/dropbox}
DEST=${DROPBOX_DEST:-/mnt/us/documents}
DICT=${DROPBOX_DICT:-/mnt/us/koreader/data/dict}
CACHE=$DIR/cache
STATE=$DIR/state.tsv   # kind<TAB>rev<TAB>local target   (kind: book | dictfile | dictarchive)
EXTS="epub pdf mobi azw fb2 txt cbz djvu"
LOG=$DIR/sync.log
LOCK=/tmp/dropbox-sync.lock
JQ=${JQ:-/mnt/us/usbnet/bin/jq}
FBINK=/mnt/us/libkh/bin/fbink
[ -f "$DIR/config" ] && . "$DIR/config"
QUIET=0; [ "$1" = "--quiet" ] && QUIET=1
TAB=$(printf '\t')

log() {
	[ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 50000 ] && mv -f "$LOG" "$LOG.old"
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}
say() {
	log "$*"
	[ $QUIET -eq 1 ] && return
	[ -x "$FBINK" ] && "$FBINK" -q -m -y -3 "$*" >/dev/null 2>&1
}

# only one sync at a time (a stale lock older than 15 min is ignored)
if [ -f "$LOCK" ] && [ $(( $(date +%s) - $(date -r "$LOCK" +%s 2>/dev/null || echo 0) )) -lt 900 ]; then
	log "already running"; exit 0
fi
touch "$LOCK"; trap 'rm -f "$LOCK" /tmp/dbx.$$.*' EXIT

[ -n "$APP_KEY" ] && [ -n "$REFRESH_TOKEN" ] || { say "Dropbox: nicht eingerichtet"; exit 1; }
[ -x "$JQ" ] || { say "Dropbox: jq fehlt"; exit 1; }

TOKEN=$(curl -fsS -m 30 https://api.dropboxapi.com/oauth2/token \
	-d grant_type=refresh_token -d refresh_token="$REFRESH_TOKEN" -d client_id="$APP_KEY" 2>>"$LOG" |
	"$JQ" -r '.access_token // empty')
[ -n "$TOKEN" ] || { say "Dropbox: keine Verbindung"; exit 1; }

api() { # api <endpoint> <json body>
	curl -fsS -m 60 -X POST "https://api.dropboxapi.com/2/$1" \
		-H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -d "$2" 2>>"$LOG"
}

# list all files (recursive, with paging) as: id<TAB>size<TAB>rev<TAB>path<TAB>lowercase path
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
	mkdir -p "$(dirname "$3")"
	if curl -fsS -m 600 -X POST https://content.dropboxapi.com/2/files/download \
		-H "Authorization: Bearer $TOKEN" -H "Dropbox-API-Arg: {\"path\":\"$1\"}" \
		-o "$3.part" 2>>"$LOG" && [ "$(wc -c < "$3.part")" -eq "$2" ]; then
		mv -f "$3.part" "$3"; return 0
	fi
	rm -f "$3.part"; return 1
}

unpack() { # unpack <archive> <target dir>
	mkdir -p "$2"
	case "$(echo "$1" | tr 'A-Z' 'a-z')" in
		*.zip) unzip -o -q "$1" -d "$2" ;;
		*.tar.gz|*.tgz) tar -xzf "$1" -C "$2" ;;
		*.tar.bz2) tar -xjf "$1" -C "$2" ;;
		*) return 1 ;;
	esac
}

[ -f "$STATE" ] || : > "$STATE"
state_rev() { awk -F"$TAB" -v t="$1" '$3==t {print $2}' "$STATE" | tail -1; }
state_set() { # state_set <kind> <rev> <target>
	awk -F"$TAB" -v t="$3" '$3!=t' "$STATE" > "$STATE.tmp"
	printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$STATE.tmp"
	mv -f "$STATE.tmp" "$STATE"
}
state_del() { awk -F"$TAB" -v t="$1" '$3!=t' "$STATE" > "$STATE.tmp"; mv -f "$STATE.tmp" "$STATE"; }

SEEN=/tmp/dbx.$$.seen
: > "$SEEN"
new=0; dicts=0; removed=0; failed=0; skipped=0

while IFS="$TAB" read -r id size rev path lower; do
	[ -n "$id" ] || continue
	case "$lower" in
	/wörterbücher/*|/woerterbuecher/*|/dictionaries/*)
		rel=${path#/*/}
		case "$lower" in
		*.zip|*.tar.gz|*.tgz|*.tar.bz2)
			name=$(basename "$rel"); name=${name%.zip}; name=${name%.tgz}; name=${name%.tar.gz}; name=${name%.tar.bz2}
			target="$DICT/$(dirname "$rel" | sed 's|^\.$||; s|$|/|; s|^/$||')$name"
			echo "$target" >> "$SEEN"
			[ "$(state_rev "$target")" = "$rev" ] && [ -d "$target" ] && continue
			cached="$CACHE/$(basename "$rel")"
			if fetch "$id" "$size" "$cached"; then
				# replace the previous version completely, but only if this script created it
				[ -n "$(state_rev "$target")" ] && rm -rf "$target"
				if unpack "$cached" "$target"; then
					state_set dictarchive "$rev" "$target"; dicts=$((dicts + 1)); log "dictionary unpacked: $rel -> $target"
				else
					failed=$((failed + 1)); log "failed to unpack $rel"
				fi
			else
				failed=$((failed + 1)); log "failed $rel"
			fi
			rm -f "$cached"
			;;
		*)
			target="$DICT/$rel"
			echo "$target" >> "$SEEN"
			[ "$(state_rev "$target")" = "$rev" ] && [ -f "$target" ] && continue
			if fetch "$id" "$size" "$target"; then
				state_set dictfile "$rev" "$target"; dicts=$((dicts + 1)); log "dictionary file: $rel"
			else failed=$((failed + 1)); log "failed $rel"; fi
			;;
		esac
		;;
	*)
		ext=${lower##*.}
		case " $EXTS " in *" $ext "*) ;; *) continue ;; esac
		target="$DEST$path"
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
# (only after a complete listing, so a network error never deletes anything)
if [ $listed -eq 1 ]; then
	awk -F"$TAB" '$1=="dictfile" || $1=="dictarchive" {print $3}' "$STATE" | while read -r target; do
		grep -qxF "$target" "$SEEN" && continue
		rm -rf "$target"; state_del "$target"; log "dictionary removed: $target"
		d=$(dirname "$target")
		while [ "$d" != "$DICT" ] && rmdir "$d" 2>/dev/null; do d=$(dirname "$d"); done
		echo x >> /tmp/dbx.$$.removed
	done
	[ -f /tmp/dbx.$$.removed ] && removed=$(wc -l < /tmp/dbx.$$.removed | tr -d " ")
fi

msg="Dropbox:"
[ $new -gt 0 ] && msg="$msg $new neue Bücher"
[ $dicts -gt 0 ] && msg="$msg $dicts Wörterbuch-Dateien neu"
[ "$removed" -gt 0 ] && msg="$msg $removed Wörterbuch-Dateien entfernt"
{ [ $dicts -gt 0 ] || [ "$removed" -gt 0 ]; } && msg="$msg (KOReader neu starten)"
[ $failed -gt 0 ] && msg="$msg $failed fehlgeschlagen"
[ $skipped -gt 0 ] && msg="$msg $skipped übersprungen (Name existiert)"
[ "$msg" = "Dropbox:" ] && msg="Dropbox: nichts Neues"
say "$msg"
