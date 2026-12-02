#!/bin/sh
# Minimal DHCP hook for weather.sh: IP, default route and DNS for wlan0
# (the stock script doesn't set a default route while the Kindle sleeps)
case "$1" in
	bound|renew)
		ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}"
		route del default dev "$interface" 2>/dev/null
		for r in $router; do route add default gw "$r" dev "$interface"; break; done
		if [ -n "$dns" ]; then
			: > /var/run/resolv.conf
			for d in $dns; do echo "nameserver $d" >> /var/run/resolv.conf; done
		fi
		;;
	deconfig)
		ifconfig "$interface" 0.0.0.0
		;;
esac
exit 0
