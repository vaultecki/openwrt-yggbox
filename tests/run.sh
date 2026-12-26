#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Tests peering, blocking and radio failure. Setup and limits: tests/lib.sh
. "$(dirname "$(readlink -f "$0")")/lib.sh"

H="$(dirname "$(readlink -f "$0")")/helper.py"
ip netns exec cb python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
ip netns exec inet python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
sleep 1
check "service on client b is reachable from a" C ca "http://[$B]:8000/"
check "box b answers pings" ip netns exec ca ping -6 -c1 -W2 "$BOXB"
deny "administration of box b blocked over Yggdrasil" C ca "http://[$BOXB]/"
check "administration reachable by cable" C ca "http://[$ADM]/"
check "Wi-Fi client reaches the box" ip netns exec wlan ping -6 -c1 -W2 "$ADM"
deny "administration blocked from the Wi-Fi" C wlan "http://[$ADM]/"
check "box a itself reaches the WAN (cross-check)" in_box a uclient-fetch -qO /dev/null "http://[2001:db8::1]:8000/"
deny "client cannot reach the WAN directly (ping)" ip netns exec ca ping -6 -c1 -W1 2001:db8::1
deny "client cannot reach the WAN directly (IPv6)" C ca "http://[2001:db8::1]:8000/"
# A client that gives itself IPv4 and uses the box as a router
ip -n ca addr add 192.168.1.5/24 dev eth0
ip -n ca route add default via 192.168.1.1
ip -n ca neigh replace 192.168.1.1 lladdr "$(ip netns exec a cat /sys/class/net/br-lan/address)" dev eth0
ip -n a route add 192.168.1.0/24 dev br-lan
ip -n inet route add 192.168.1.0/24 via 198.51.100.2
deny "client cannot reach the WAN directly (IPv4)" C ca "http://198.51.100.1:8000/"
ip -n inet -6 route add 300::/8 via 2001:db8::2
deny "box does not answer pings from the WAN over IPv6" ip netns exec inet ping -6 -c1 -W1 2001:db8::2
ip -n inet -6 neigh flush dev eth0
check "but neighbour discovery on the WAN works" sh -c "ip netns exec inet ping -6 -c1 -W1 2001:db8::2; ip -n inet -6 neigh show 2001:db8::2 | grep lladdr"
deny "WAN cannot reach clients" ip netns exec inet ping -6 -c1 -W1 "$A"

# The second lock: nothing gets out while the firewall restarts or if it does not load
quick="$(ip netns exec ca python3 "$H" refused 2001:db8::1)"
check "client is refused at once, without waiting ($quick)" [ "$quick" = refused ]
leaks() { # command on box a while a client keeps trying to get out
	ip netns exec inet python3 "$H" count 7777 5 >"$T/leaks" & local w=$!
	ip netns exec ca python3 "$H" spray 4 7777 2001:db8::1 198.51.100.1 &
	sleep 1; in_box a sh -c "$1" >/dev/null 2>&1; wait $w; n="$(cat "$T/leaks")"
}
restart='fw4 flush; fw4 start'
leaks "$restart; sleep 1; $restart"; check "nothing leaks while the firewall restarts ($n)" [ "$n" = 0 ]
echo 'chain broken { nonsense }' >"$T/a/etc/nftables.d/99-own.nft"
leaks "$restart"; check "nothing leaks if the firewall does not load ($n)" [ "$n" = 0 ]
deny "really not loaded" ip netns exec a nft list table inet fw4
deny "then no administration from the Wi-Fi" C wlan "http://[$ADM]/"
deny "nor from the Ygg network" C cb "http://[$(in_box a ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+' | head -n1)]/"
deny "nor from the WAN" C inet "http://[2001:db8::2]/"
deny "nor from the WAN by IPv4" C inet "http://198.51.100.2/"
check "but by cable" C ca "http://[$ADM]/"
rm "$T/a/etc/nftables.d/99-own.nft"; in_box a sh -c "$restart" >/dev/null 2>&1
deny "afterwards the emergency firewall is gone" ip netns exec a nft list table inet yggbox_emergency

# Cross-check: with both locks open, the same connections must work
for i in 32703 32704 32705; do ip netns exec a ip -6 rule del pref $i; done; ip netns exec a ip -4 rule del pref 32705
ip netns exec a nft delete table ip6 yggbox_tor
ip netns exec a nft insert rule inet fw4 forward accept
ip netns exec a nft insert rule inet fw4 input accept
check "cross-check: without firewall the box would answer the WAN" ip netns exec inet ping -6 -c1 -W1 2001:db8::2
check "cross-check: without firewall the client would reach the WAN (IPv6)" C ca "http://[2001:db8::1]:8000/"
check "cross-check: without firewall the client would reach the WAN (IPv4)" C ca "http://198.51.100.1:8000/"
check "cross-check: without firewall a ping would reach the WAN" ip netns exec ca ping -6 -c1 -W1 2001:db8::1
check "cross-check: without firewall the WAN would reach the client" ip netns exec inet ping -6 -c1 -W1 "$A"
ip netns exec a nft delete table inet fw4
leaks true; check "cross-check: without both locks packets would leak ($n)" [ "$n" -gt 100 ]
in_box a sh -c "ip -6 rule add pref 32705 table 78; ip -4 rule add pref 32705 table 78; ip -6 route add prohibit default table 78; ip -4 route add prohibit default table 78; $restart" >/dev/null 2>&1
deny "blocked again after restarting the firewall" C ca "http://[2001:db8::1]:8000/"
check "forwarding is on (blocking tests are meaningful)" sh -c "! grep -q 'forwarding is off' $T/a.log"
# A client on the same LAN poses as the router
router="$(ip -n ca -6 route show default | grep -oP 'via \K\S+' | head -n1)"
forge() {
	ip netns exec ca ping -6 -c1 -W1 "$router%eth0" >/dev/null 2>&1
	ip netns exec wlan python3 "$H" raw ra 2001:db8:bad::; ip netns exec wlan python3 "$H" raw na "$router"
}
fooled() { ip -n ca -6 addr show dev eth0 | grep -q 2001:db8:bad:; }
hijacked() { ip -n ca -6 neigh show "$router" | grep -q "$(ip netns exec wlan cat /sys/class/net/eth0/address)"; }
forge
deny "forged router advertisement does not reach other clients" fooled
deny "client cannot take over the address of the box" hijacked
ip netns exec a nft flush chain bridge yggbox forward
forge
check "cross-check: without the filter the advertisement would arrive" fooled
check "cross-check: without the filter the address would be taken over" hijacked
ip -n ca -6 route del default via "$(ip -n wlan -6 addr show dev eth0 scope link | grep -oP 'inet6 \K[^/]+')" 2>/dev/null
ip -n ca -6 neigh flush dev eth0
in_box a fw4 restart >/dev/null 2>&1

# Limits per node, whatever address it uses. a is asked for its own name, which it answers at once
# (4 kbytes at once are at most 77 queries of 53 bytes, plus what is refilled meanwhile)
BOXA="$(in_box a ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+' | head -n1)"
ZONE="$(python3 -c 'import base64,ipaddress,sys;print(base64.b32encode(ipaddress.ip_address(sys.argv[1]).packed).decode().rstrip("=").lower())' "$BOXA").meshname"
B2="$(python3 -c 'import ipaddress,sys;print(ipaddress.ip_address(sys.argv[1])+1)' "$B")"
ip -n cb addr add "$B2/64" dev eth0 nodad
flood() { ip netns exec cb python3 "$H" flood "$BOXA" "$ZONE" 300 "$@"; }
within() { [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; }
n="$(flood "$B" "$B2")"; check "DNS flood from one node with two addresses is limited ($n of 300 answered)" within "$n" 20 90
sleep 3
n="$(ip netns exec cb python3 "$H" flood "$BOXA" "$ZONE" 5)"; check "normal queries get through again" within "$n" 5 5
ip netns exec a nft delete table ip6 yggbox_limit
n="$(flood "$B" "$B2")"; check "cross-check: without the limit more would be answered ($n)" within "$n" 150 300
in_box a fw4 restart >/dev/null 2>&1
check "limits are back after restarting the firewall" ip netns exec a nft list table ip6 yggbox_limit
# Without a basic connection, the blocking and failure tests say nothing
[ $fail = 0 ] || summary

sent() { ip netns exec a cat /sys/class/net/$1/statistics/tx_bytes 2>/dev/null; }
load() {
	local b5 b2; b5=$(sent mesh5g); b2=$(sent mesh2g)
	ip netns exec ca ping -6 -c20 -i0.02 -s1200 "$B" >/dev/null
	d5=$(( $(sent mesh5g)-b5 )); d2=$(( $(sent mesh2g)-b2 ))
}
lost() { grep -oE '[0-9]+ packets transmitted, [0-9]+ received' "$T/ping.log"; }
load; check "traffic uses 5 GHz ($d5 versus $d2 bytes)" [ $d5 -gt $((d2*3)) ]
# Radio failure: the link stays up, packets disappear
drop() { ip netns exec "$1" nft "add table netdev t; add chain netdev t c { type filter hook ingress device mesh5g priority 0; policy drop; }"; }
ip netns exec ca ping -6 -D -i0.2 -w 9 "$B" >"$T/ping.log" 2>&1 &
p=$!
sleep 2; drop a; drop b; wait $p
gap="$(grep 'bytes from' "$T/ping.log" | sed 's/^\[\([0-9.]*\)\].*/\1/' | awk 'p&&$1-p>m{m=$1-p}{p=$1}END{printf "%.1f",m}')"
echo "        $(lost)"
check "5 GHz fails: continues over 2.4 GHz, gap ${gap} s" ip netns exec ca ping -6 -c1 -W2 "$B"
for b in a b; do ip netns exec $b nft delete table netdev t; done
wait_for 20 two_links; load
check "back to 5 GHz ($d5 versus $d2 bytes)" [ $d5 -gt $((d2*3)) ]
summary
