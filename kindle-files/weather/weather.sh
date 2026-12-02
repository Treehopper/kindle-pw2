#!/bin/sh
# Weather screensaver for Kindle PW2 (firmware 5.12).
# Draws weather.png over the stock sleep screen and wakes the Kindle every INTERVAL_MIN to refresh it.
# Turn off: create weather/DISABLED on the USB drive (takes effect on the next restart).

DIR=/mnt/us/weather
IMG=$DIR/weather.png
LOG=$DIR/weather.log
PATH=/usr/sbin:/sbin:/usr/bin:/bin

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

wait_wifi() {
	i=0
	while [ $i -lt "$1" ]; do
		wifi_up && return 0
		sleep 1; i=$((i + 1))
	done
	return 1
}

download() {
	[ -n "$URL" ] || return 1
	if curl -fsS -m 30 -o "$IMG.new" "$URL" 2>>"$LOG" && [ -s "$IMG.new" ]; then
		mv -f "$IMG.new" "$IMG"; log "downloaded"; return 0
	fi
	rm -f "$IMG.new"; log "download failed"; return 1
}

draw() {
	[ -s "$IMG" ] || return 1
	eips -f -g "$IMG" >/dev/null 2>&1 && log "drawn"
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
		target=$(( $(date +%s) + s ))
		th=$(date -d "@$target" +%H 2>/dev/null); th=${th#0}
		if [ -n "$th" ]; then
			q=0
			if [ "$QUIET_FROM" -lt "$QUIET_TO" ]; then
				[ "$th" -ge "$QUIET_FROM" ] && [ "$th" -lt "$QUIET_TO" ] && q=1
			else
				{ [ "$th" -ge "$QUIET_FROM" ] || [ "$th" -lt "$QUIET_TO" ]; } && q=1
			fi
			if [ $q -eq 1 ]; then
				# wake at QUIET_TO instead
				now_h=$(date +%H); now_h=${now_h#0}; now_m=$(date +%M); now_m=${now_m#0}
				hours=$(( (QUIET_TO - now_h + 24) % 24 ))
				[ $hours -eq 0 ] && hours=24
				s=$(( hours * 3600 - now_m * 60 + 120 ))
			fi
		fi
	fi
	echo $s
}

[ -f "$DIR/DISABLED" ] && { log "disabled, exiting"; exit 0; }
log "started"

lipc-wait-event -m com.lab126.powerd goingToScreenSaver,readyToSuspend,wakeupFromSuspend,outOfScreenSaver |
while read -r event rest; do
	load_config
	case "$event" in
		goingToScreenSaver)
			# quick refresh if Wi-Fi is still up, then cover the stock sleep screen
			wifi_up && download
			sleep 3
			draw
			;;
		readyToSuspend)
			if [ "$INTERVAL_MIN" -gt 0 ] 2>/dev/null; then
				s=$(next_wakeup)
				lipc-set-prop com.lab126.powerd rtcWakeup "$s" && log "next wake-up in $((s / 60)) min"
			fi
			;;
		wakeupFromSuspend)
			if in_quiet_hours || airplane_mode || [ "$INTERVAL_MIN" -le 0 ] 2>/dev/null; then
				draw; continue
			fi
			lipc-set-prop com.lab126.powerd deferSuspend $((WIFI_WAIT + 40)) 2>/dev/null
			lipc-set-prop com.lab126.wifid enable 1 2>/dev/null
			if wait_wifi "$WIFI_WAIT"; then download; else log "no Wi-Fi"; fi
			draw
			lipc-set-prop com.lab126.powerd deferSuspend 1 2>/dev/null
			;;
	esac
done
