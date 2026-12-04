#!/bin/sh
# Weather screensaver for Kindle PW2 (firmware 5.12).
# Draws weather.png over the stock sleep screen and wakes the Kindle every INTERVAL_MIN to refresh it.
# While online it also runs the Dropbox book sync (dropbox/sync.sh), if installed.
# Settings: weather/config on the USB drive.
# Turn off: create weather/DISABLED (file or folder, e.g. via KOReader's file browser) and restart.
# Runs from a copy in /var/tmp (see weather-screensaver.conf), so the USB drive stays unmountable.

DIR=/mnt/us/weather
IMG=$DIR/weather.png
LOG=$DIR/weather.log
BUSY=/tmp/weather.busy
ARMED=/tmp/weather.armed
LAST_OK=$DIR/.last_download
SYNC=/mnt/us/dropbox/sync.sh
PATH=/usr/sbin:/sbin:/usr/bin:/bin
FBINK=/mnt/us/libkh/bin/fbink
[ -x "$FBINK" ] || FBINK=/mnt/us/usbnet/bin/fbink

log() {
	[ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 100000 ] && mv -f "$LOG" "$LOG.old"
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}

# strip leading zeros so "08" isn't read as an invalid octal number
num() { n=$(echo "$1" | sed 's/^0*//'); echo "${n:-0}"; }

load_config() {
	URL=""; INTERVAL_MIN=180; QUIET_FROM=23; QUIET_TO=5; WIFI_WAIT=45
	GITHUB_TOKEN=""; GITHUB_REPO=""; FRESH_MIN=25; STALE_MIN=120
	[ -f "$DIR/config" ] && . "$DIR/config"
	INTERVAL_MIN=$(num "$INTERVAL_MIN"); QUIET_FROM=$(num "$QUIET_FROM")
	QUIET_TO=$(num "$QUIET_TO"); WIFI_WAIT=$(num "$WIFI_WAIT")
}

powerd_state() { lipc-get-prop com.lab126.powerd state 2>/dev/null; }
# "asleep" = screensaver up, including the phase where powerd is getting ready to suspend
# (that's when a timed refresh runs and deferSuspend keeps the Kindle awake)
asleep() { case "$(powerd_state)" in screenSaver|readyToSuspend|suspending) return 0 ;; esac; return 1; }
airplane_mode() { [ "$(lipc-get-prop com.lab126.cmd wirelessEnable 2>/dev/null)" = "0" ]; }
wifi_up() { [ "$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)" = "CONNECTED" ]; }
wpa_connected() { wpa_cli -i wlan0 status 2>/dev/null | grep -q "^wpa_state=COMPLETED"; }

# render time of the published image (stamp.txt next to it), as epoch seconds
image_stamp() { curl -fsS -m 15 "${URL%/*}/stamp.txt" 2>/dev/null | tr -dc '0-9'; }

# Ask GitHub to render a fresh image if the published one is older than FRESH_MIN minutes,
# and wait (up to ~2.5 min) until the new one is online. Needs GITHUB_TOKEN + GITHUB_REPO in config.
ensure_fresh() {
	[ -n "$GITHUB_TOKEN" ] && [ -n "$GITHUB_REPO" ] || return 0
	old=$(image_stamp); [ -n "$old" ] || old=0
	[ $(( $(date +%s) - old )) -lt $((FRESH_MIN * 60)) ] && return 0
	# token via stdin (-K -), so it never shows up in the process list
	code=$(printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN" | curl -sS -m 20 -K - -o /dev/null -w '%{http_code}' \
		-X POST -H "Accept: application/vnd.github+json" -d '{"ref":"main"}' \
		"https://api.github.com/repos/$GITHUB_REPO/actions/workflows/weather.yml/dispatches" 2>>"$LOG")
	if [ "$code" != "204" ]; then log "render request failed (HTTP $code)"; return 1; fi
	log "render requested"
	i=0
	while [ $i -lt 15 ]; do
		sleep 10; i=$((i + 1))
		new=$(image_stamp)
		[ -n "$new" ] && [ "$new" -gt "$old" ] && { log "fresh image after $((i * 10))s"; return 0; }
	done
	log "no fresh image after 150s"; return 1
}

# warning for the status line if the image is older than STALE_MIN minutes
stale_note() {
	st=$(image_stamp)
	[ -n "$st" ] || return 0
	age=$(( ($(date +%s) - st) / 60 ))
	[ "$age" -ge "$STALE_MIN" ] && echo "Wetter veraltet (Stand $(date -d "@$st" '+%d.%m. %H:%M' 2>/dev/null))"
}

download() {
	[ -n "$URL" ] || return 1
	if curl -fsS -m 30 -o "$IMG.new" "$URL" 2>>"$LOG" && [ -s "$IMG.new" ]; then
		date '+%H:%M' > "$LAST_OK"
		if cmp -s "$IMG.new" "$IMG"; then rm -f "$IMG.new"; log "downloaded (unchanged)"; return 2; fi
		mv -f "$IMG.new" "$IMG"; log "downloaded"; return 0
	fi
	rm -f "$IMG.new"; log "download failed"; return 1
}

# draw the image, then a status line at the bottom: when it was fetched and the battery level
draw() {
	asleep || return 1  # never draw over the home screen or a book
	[ -s "$IMG" ] || return 1
	eips -f -g "$IMG" >/dev/null 2>&1 || return 1
	batt=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
	last=$(cat "$LAST_OK" 2>/dev/null)
	status="Abgerufen ${last:-?} Uhr · Akku ${batt:-?} %"
	[ -n "$1" ] && status="$status · $1"
	[ -x "$FBINK" ] && "$FBINK" -q -m -y -2 "$status" >/dev/null 2>&1
	log "drawn ($status)"
}

# $1 = --quick on timed wake-ups (books only, time-limited); full sync when going to sleep with Wi-Fi
run_sync() { [ -f "$SYNC" ] && /bin/sh "$SYNC" --quiet $1; }
# a refresh/sync is running (flag younger than 30 min; an older one is stale)
busy() { [ -f "$BUSY" ] && [ $(( $(date +%s) - $(date -r "$BUSY" +%s 2>/dev/null || echo 0) )) -lt 1800 ]; }

hour_in_quiet() { # hour_in_quiet <hour>
	[ "$QUIET_FROM" = "$QUIET_TO" ] && return 1
	if [ "$QUIET_FROM" -lt "$QUIET_TO" ]; then
		[ "$1" -ge "$QUIET_FROM" ] && [ "$1" -lt "$QUIET_TO" ]
	else
		[ "$1" -ge "$QUIET_FROM" ] || [ "$1" -lt "$QUIET_TO" ]
	fi
}
in_quiet_hours() { hour_in_quiet "$(num "$(date +%H)")"; }

# seconds until the next wake-up, skipping quiet hours
next_wakeup() {
	s=$((INTERVAL_MIN * 60))
	th=$(date -d "@$(( $(date +%s) + s ))" +%H 2>/dev/null)
	if [ -n "$th" ] && hour_in_quiet "$(num "$th")"; then
		now_h=$(num "$(date +%H)"); now_m=$(num "$(date +%M)")
		hours=$(( (QUIET_TO - now_h + 24) % 24 ))
		[ $hours -eq 0 ] && hours=24
		s=$(( hours * 3600 - now_m * 60 + 120 ))
	fi
	echo $s
}

# Runs in the background after a timed wake-up, so the main loop can keep the Kindle awake.
# While the Kindle sleeps, its Wi-Fi daemon won't connect on its own, so we do it by hand:
# wpa_supplicant reconnect -> DHCP (with default route) -> download -> undo everything.
refresh() {
	manual=0
	if ! wifi_up; then
		manual=1  # from here on we always undo what we started
		wpa_cli -i wlan0 reconnect >/dev/null 2>&1
		i=0
		while [ $i -lt "$WIFI_WAIT" ] && ! wpa_connected; do sleep 1; i=$((i + 1)); done
		# DHCP occasionally fails right after associating; one retry after 3 s
		if wpa_connected && { busybox udhcpc -i wlan0 -q -n -t 5 -T 3 -s "$DIR/udhcpc.sh" >/dev/null 2>&1 ||
			{ sleep 3; busybox udhcpc -i wlan0 -q -n -t 5 -T 3 -s "$DIR/udhcpc.sh" >/dev/null 2>&1; }; }; then
			online=1; log "Wi-Fi after ${i}s"
		else
			online=0; log "no Wi-Fi after ${i}s"
		fi
	else
		online=1
	fi
	if [ $online -eq 1 ]; then
		ensure_fresh
		download; rc=$?
		if [ $rc -eq 1 ]; then draw "kein Download"; else draw "$(stale_note)"; fi
		run_sync --quick
	else
		draw "kein WLAN"
	fi
	# undo our manual connection - unless the user woke the Kindle meanwhile and the stock
	# Wi-Fi is taking over (it gets the same DHCP lease, so leaving it is harmless)
	if [ $manual -eq 1 ] && asleep; then
		route del default dev wlan0 2>/dev/null
		ifconfig wlan0 0.0.0.0 2>/dev/null
		wpa_cli -i wlan0 disconnect >/dev/null 2>&1
	fi
	rm -f "$BUSY"
}

# after going to sleep with Wi-Fi still up: fetch a fresh image and sync books in the background
refresh_online() {
	ensure_fresh
	download && draw "$(stale_note)"
	run_sync
	rm -f "$BUSY"
}

[ -e "$DIR/DISABLED" ] && { log "disabled, exiting"; exit 0; }
rm -f "$BUSY" "$ARMED"
log "started"

lipc-wait-event -m com.lab126.powerd goingToScreenSaver,readyToSuspend,wakeupFromSuspend,outOfScreenSaver |
while read -r event rest; do
	load_config
	case "$event" in
		goingToScreenSaver)
			rm -f "$ARMED"
			sleep 3
			draw
			if wifi_up && ! busy; then touch "$BUSY"; refresh_online & fi
			;;
		readyToSuspend)
			# keep the Kindle awake while a background refresh/sync is still running (max. 30 min)
			if busy; then
				lipc-set-prop -i com.lab126.powerd deferSuspend 10 2>>"$LOG"
				continue
			fi
			# powerd forgets rtcWakeup between suspend attempts, so set it on every readyToSuspend
			# (they come every ~5 s); only log the first one per sleep
			if [ "$INTERVAL_MIN" -gt 0 ] && ! airplane_mode; then
				s=$(next_wakeup)
				if lipc-set-prop -i com.lab126.powerd rtcWakeup "$s" && [ ! -f "$ARMED" ]; then
					touch "$ARMED"; log "next wake-up in $((s / 60)) min"
				fi
			fi
			;;
		wakeupFromSuspend)
			rm -f "$ARMED"
			# a power-button wake leaves the screensaver within a second or two; only timed wake-ups stay asleep
			sleep 2
			asleep || continue
			if in_quiet_hours || airplane_mode || [ "$INTERVAL_MIN" -le 0 ]; then continue; fi
			if ! busy; then touch "$BUSY"; refresh & fi
			;;
		outOfScreenSaver)
			rm -f "$ARMED"
			;;
	esac
done
