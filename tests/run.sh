#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Prüft Peering, Sperren und Funkausfall. Aufbau und Grenzen: tests/lib.sh
. "$(dirname "$(readlink -f "$0")")/lib.sh"

ip netns exec cb python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
ip netns exec inet python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
sleep 1
check "Dienst auf Client b ist von a aus erreichbar" C ca "http://[$B]:8000/"
check "Box b antwortet auf Ping" ip netns exec ca ping -6 -c1 -W2 "$BOXB"
deny "Verwaltung von Box b über Yggdrasil gesperrt" C ca "http://[$BOXB]/"
check "Verwaltung per Kabel erreichbar" C ca "http://[$ADM]/"
check "Client im WLAN erreicht die Box" ip netns exec wlan ping -6 -c1 -W2 "$ADM"
deny "Verwaltung aus dem WLAN gesperrt" C wlan "http://[$ADM]/"
check "Box a selbst erreicht das WAN (Gegenprobe)" in_box a uclient-fetch -qO /dev/null "http://[2001:db8::1]:8000/"
deny "Client kommt nicht direkt ins WAN (Ping)" ip netns exec ca ping -6 -c1 -W1 2001:db8::1
deny "Client kommt nicht direkt ins WAN (IPv6)" C ca "http://[2001:db8::1]:8000/"
# Client, der sich selbst IPv4 gibt und die Box als Router benutzt
ip -n ca addr add 192.168.1.5/24 dev eth0
ip -n ca route add default via 192.168.1.1
ip -n ca neigh replace 192.168.1.1 lladdr "$(ip netns exec a cat /sys/class/net/br-lan/address)" dev eth0
ip -n a route add 192.168.1.0/24 dev br-lan
ip -n inet route add 192.168.1.0/24 via 198.51.100.2
deny "Client kommt nicht direkt ins WAN (IPv4)" C ca "http://198.51.100.1:8000/"
ip -n inet -6 route add 300::/8 via 2001:db8::2
deny "WAN erreicht Clients nicht" ip netns exec inet ping -6 -c1 -W1 "$A"

# Gegenprobe: Mit geöffneter Firewall müssen dieselben Verbindungen klappen
ip netns exec a nft delete table ip6 yggbox_tor
ip netns exec a nft insert rule inet fw4 forward accept
check "Gegenprobe: ohne Firewall käme der Client ins WAN (IPv6)" C ca "http://[2001:db8::1]:8000/"
check "Gegenprobe: ohne Firewall käme der Client ins WAN (IPv4)" C ca "http://198.51.100.1:8000/"
check "Gegenprobe: ohne Firewall käme ein Ping ins WAN" ip netns exec ca ping -6 -c1 -W1 2001:db8::1
check "Gegenprobe: ohne Firewall käme das WAN zum Client" ip netns exec inet ping -6 -c1 -W1 "$A"
in_box a fw4 restart >/dev/null 2>&1
deny "Sperre nach Firewall-Neustart wieder aktiv" C ca "http://[2001:db8::1]:8000/"
check "Weiterleitung ist an (Sperrtests aussagekräftig)" sh -c "! grep -q 'Weiterleitung ist aus' $T/a.log"
# Ohne Grundverbindung sagen die Sperr- und Ausfalltests nichts aus
[ $fail = 0 ] || summary

sent() { ip netns exec a cat /sys/class/net/$1/statistics/tx_bytes 2>/dev/null; }
load() {
	local b5 b2; b5=$(sent mesh5g); b2=$(sent mesh2g)
	ip netns exec ca ping -6 -c20 -i0.02 -s1200 "$B" >/dev/null
	d5=$(( $(sent mesh5g)-b5 )); d2=$(( $(sent mesh2g)-b2 ))
}
lost() { grep -oE '[0-9]+ packets transmitted, [0-9]+ received' "$T/ping.log"; }
load; check "Verkehr nutzt 5 GHz ($d5 gegen $d2 Byte)" [ $d5 -gt $((d2*3)) ]
# Funkausfall: Leitung bleibt da, Pakete verschwinden
drop() { ip netns exec "$1" nft "add table netdev t; add chain netdev t c { type filter hook ingress device mesh5g priority 0; policy drop; }"; }
ip netns exec ca ping -6 -D -i0.2 -w 9 "$B" >"$T/ping.log" 2>&1 &
p=$!
sleep 2; drop a; drop b; wait $p
gap="$(grep 'bytes from' "$T/ping.log" | sed 's/^\[\([0-9.]*\)\].*/\1/' | awk 'p&&$1-p>m{m=$1-p}{p=$1}END{printf "%.1f",m}')"
echo "        $(lost)"
check "5 GHz fällt aus: weiter über 2,4 GHz, Lücke ${gap} s" ip netns exec ca ping -6 -c1 -W2 "$B"
for b in a b; do ip netns exec $b nft delete table netdev t; done
wait_for 20 two_links; load
check "zurück auf 5 GHz ($d5 gegen $d2 Byte)" [ $d5 -gt $((d2*3)) ]
summary
