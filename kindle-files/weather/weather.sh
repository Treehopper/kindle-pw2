#!/bin/sh
# Weather screensaver for Kindle PW2 (firmware 5.12).
# Draws weather.png over the stock sleep screen and wakes the Kindle every INTERVAL_MIN to refresh it.
# Settings: weather/config on the USB drive. Turn off: create weather/DISABLED and restart.

DIR=/mnt/us/weather
IMG=$DIR/weather.png
LOG=$DIR/weather.log
BUSY=/tmp/weather.busy
ARMED=/tmp/weather.armed
LAST_OK=$DIR/.last_download
PATH=/usr/sbin:/sbin:/usr/bin:/bin
FBINK=/mnt/us/libkh/bin/fbink
[ -x "$FBINK" ] || FBINK=/mnt/us/usbnet/bin/fbink

log() {
	[ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 100000 ] && mv -f "$LOG" "$LOG.old"
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}

load_config() {
	URL=""; INTERVAL_MIN=180; QUIET_FROM=23; QUIET_TO=5; WIFI_WAIT=45
	[ -f "$DIR/config" ] && . "$DIR/config"
}

airplane_mode() { [ "$(lipc-get-prop com.lab126.cmd wirelessEnable 2>/dev/null)" = "0" ]; }
wifi_up() { [ "$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)" = "CONNECTED" ]; }

download() {
	[ -n "$URL" ] || return 1
	if curl -fsS -m 30 -o "$IMG.new" "$URL" 2>>"$LOG" && [ -s "$IMG.new" ]; then
		mv -f "$IMG.new" "$IMG"; date '+%H:%M' > "$LAST_OK"; log "downloaded"; return 0
	fi
	rm -f "$IMG.new"; log "download failed"; return 1
}

# draw the image, then a status line at the bottom: when it was fetched and the battery level
draw() {
	[ -s "$IMG" ] || return 1
	eips -f -g "$IMG" >/dev/null 2>&1 || return 1
	batt=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
	last=$(cat "$LAST_OK" 2>/dev/null)
	status="Abgerufen ${last:-?} Uhr · Akku ${batt:-?} %"
	[ -n "$1" ] && status="$status · $1"
	[ -x "$FBINK" ] && "$FBINK" -q -m -y -2 "$status" >/dev/null 2>&1
	log "drawn ($status)"
}

in_quiet_hours() {
	[ "$QUIET_FROM" = "$QUIET_TO" ] && return 1
	h=$(date +%H); h=${h#0}
	if [ "$QUIET_FROM" -lt "$QUIET_TO" ]; then
		[ "$h" -ge "$QUIET_FROM" ] && [ "$h" -lt "$QUIET_TO" ]
	else
		[ "$h" -ge "$QUIET_FROM" ] || [ "$h" -lt "$QUIET_TO" ]
	fi
}

# seconds until the next wake-up, skipping quiet hours
next_wakeup() {
	s=$((INTERVAL_MIN * 60))
	if [ "$QUIET_FROM" != "$QUIET_TO" ]; then
		th=$(date -d "@$(( $(date +%s) + s ))" +%H 2>/dev/null); th=${th#0}
		q=0
		if [ -n "$th" ]; then
			if [ "$QUIET_FROM" -lt "$QUIET_TO" ]; then
				[ "$th" -ge "$QUIET_FROM" ] && [ "$th" -lt "$QUIET_TO" ] && q=1
			else
				{ [ "$th" -ge "$QUIET_FROM" ] || [ "$th" -lt "$QUIET_TO" ]; } && q=1
			fi
		fi
		if [ $q -eq 1 ]; then
			now_h=$(date +%H); now_h=${now_h#0}; now_m=$(date +%M); now_m=${now_m#0}
			hours=$(( (QUIET_TO - now_h + 24) % 24 ))
			[ $hours -eq 0 ] && hours=24
			s=$(( hours * 3600 - now_m * 60 + 120 ))
		fi
	fi
	echo $s
}

# runs in the background after a timed wake-up, so the main loop can keep the Kindle awake
refresh() {
	touch "$BUSY"
	if ! wifi_up; then
		lipc-set-prop com.lab126.wifid enable 1 2>/dev/null
		lipc-set-prop com.lab126.cmd ensureConnection "wifi" 2>/dev/null
	fi
	i=0
	while [ $i -lt "$WIFI_WAIT" ] && ! wifi_up; do sleep 1; i=$((i + 1)); done
	if wifi_up; then
		log "Wi-Fi after ${i}s"
		if download; then draw; else draw "kein Download"; fi
	else
		log "no Wi-Fi after ${i}s"
		draw "kein WLAN"
	fi
	rm -f "$BUSY"
}

[ -f "$DIR/DISABLED" ] && { log "disabled, exiting"; exit 0; }
rm -f "$BUSY" "$ARMED"
log "started"

lipc-wait-event -m com.lab126.powerd goingToScreenSaver,readyToSuspend,wakeupFromSuspend,outOfScreenSaver |
while read -r event rest; do
	load_config
	case "$event" in
		goingToScreenSaver)
			rm -f "$ARMED"
			wifi_up && download
			sleep 3
			draw
			;;
		readyToSuspend)
			# keep the Kindle awake while a background refresh is still running (max. 2 min)
			if [ -f "$BUSY" ] && [ $(( $(date +%s) - $(date -r "$BUSY" +%s) )) -lt 120 ]; then
				lipc-set-prop -i com.lab126.powerd deferSuspend 10 2>>"$LOG"
				continue
			fi
			if [ "$INTERVAL_MIN" -gt 0 ] 2>/dev/null && [ ! -f "$ARMED" ]; then
				s=$(next_wakeup)
				lipc-set-prop -i com.lab126.powerd rtcWakeup "$s" && touch "$ARMED" && log "next wake-up in $((s / 60)) min"
			fi
			;;
		wakeupFromSuspend)
			rm -f "$ARMED"
			if in_quiet_hours || airplane_mode || ! [ "$INTERVAL_MIN" -gt 0 ] 2>/dev/null; then
				continue
			fi
			[ -f "$BUSY" ] || refresh &
			;;
		outOfScreenSaver)
			rm -f "$ARMED" "$BUSY"
			;;
	esac
done
