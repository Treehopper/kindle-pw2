#!/bin/sh
# One-way Dropbox -> Kindle sync for KOReader books and dictionaries.
# - Books (epub, pdf, ...) from the Dropbox app folder go to documents/Dropbox/
# - Everything under Wörterbücher/ (or dictionaries/) goes to koreader/data/dict/;
#   .zip/.tar.gz/.tgz/.tar.bz2 archives there are unpacked into their own folder.
# Never deletes anything on the Kindle.
# Settings and token: dropbox/config on the USB drive (not in the repo).
# Usage: sync.sh [--quiet]   (without --quiet it shows the result at the bottom of the screen)

DIR=${DROPBOX_DIR:-/mnt/us/dropbox}
DEST=${DROPBOX_DEST:-/mnt/us/documents/Dropbox}
DICT=${DROPBOX_DICT:-/mnt/us/koreader/data/dict}
CACHE=$DIR/cache
EXTS="epub pdf mobi azw fb2 txt cbz djvu"
LOG=$DIR/sync.log
LOCK=/tmp/dropbox-sync.lock
JQ=${JQ:-/mnt/us/usbnet/bin/jq}
FBINK=/mnt/us/libkh/bin/fbink
[ -f "$DIR/config" ] && . "$DIR/config"
QUIET=0; [ "$1" = "--quiet" ] && QUIET=1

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

# list all files (recursive, with paging) as: id<TAB>size<TAB>path<TAB>lowercase path
LIST=/tmp/dbx.$$.list
page=$(api files/list_folder '{"path":"","recursive":true}') || { say "Dropbox: Fehler beim Auflisten"; exit 1; }
while :; do
	echo "$page" | "$JQ" -r '.entries[] | select(.[".tag"]=="file") | [.id, (.size|tostring), .path_display, .path_lower] | @tsv' >> "$LIST"
	[ "$(echo "$page" | "$JQ" -r '.has_more')" = "true" ] || break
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
same_size() { [ -f "$1" ] && [ "$(wc -c < "$1")" -eq "$2" ]; }

unpack() { # unpack <archive> <target dir>
	mkdir -p "$2"
	case "$(echo "$1" | tr 'A-Z' 'a-z')" in
		*.zip) unzip -o -q "$1" -d "$2" ;;
		*.tar.gz|*.tgz) tar -xzf "$1" -C "$2" ;;
		*.tar.bz2) tar -xjf "$1" -C "$2" ;;
		*) return 1 ;;
	esac
}

new=0; dicts=0; failed=0
TAB=$(printf '\t')
while IFS="$TAB" read -r id size path lower; do
	[ -n "$id" ] || continue
	case "$lower" in
	/wörterbücher/*|/woerterbuecher/*|/dictionaries/*)
		rel=${path#/*/}
		case "$lower" in
		*.zip|*.tar.gz|*.tgz|*.tar.bz2)
			cached="$CACHE/$rel"
			same_size "$cached" "$size" && continue
			name=$(basename "$rel"); name=${name%.zip}; name=${name%.tgz}; name=${name%.tar.gz}; name=${name%.tar.bz2}
			if fetch "$id" "$size" "$cached" && unpack "$cached" "$DICT/$name"; then
				dicts=$((dicts + 1)); log "dictionary unpacked: $rel"
			else
				failed=$((failed + 1)); rm -f "$cached"; log "failed dictionary $rel"
			fi
			;;
		*)
			same_size "$DICT/$rel" "$size" && continue
			if fetch "$id" "$size" "$DICT/$rel"; then dicts=$((dicts + 1)); log "dictionary file: $rel"
			else failed=$((failed + 1)); log "failed $rel"; fi
			;;
		esac
		;;
	*)
		ext=${lower##*.}
		case " $EXTS " in *" $ext "*) ;; *) continue ;; esac
		same_size "$DEST$path" "$size" && continue
		if fetch "$id" "$size" "$DEST$path"; then new=$((new + 1)); log "downloaded $path"
		else failed=$((failed + 1)); log "failed $path"; fi
		;;
	esac
done < "$LIST"

msg="Dropbox:"
[ $new -gt 0 ] && msg="$msg $new neue Bücher"
[ $dicts -gt 0 ] && msg="$msg $dicts Wörterbuch-Dateien (KOReader neu starten)"
[ $failed -gt 0 ] && msg="$msg $failed fehlgeschlagen"
[ "$msg" = "Dropbox:" ] && msg="Dropbox: nichts Neues"
say "$msg"
