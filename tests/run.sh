#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Tests peering, blocking and radio failure. Setup and limits: tests/lib.sh
. "$(dirname "$(readlink -f "$0")")/lib.sh"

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
deny "WAN cannot reach clients" ip netns exec inet ping -6 -c1 -W1 "$A"

# Cross-check: with the firewall open, the same connections must work
ip netns exec a nft delete table ip6 yggbox_tor
ip netns exec a nft insert rule inet fw4 forward accept
check "cross-check: without firewall the client would reach the WAN (IPv6)" C ca "http://[2001:db8::1]:8000/"
check "cross-check: without firewall the client would reach the WAN (IPv4)" C ca "http://198.51.100.1:8000/"
check "cross-check: without firewall a ping would reach the WAN" ip netns exec ca ping -6 -c1 -W1 2001:db8::1
check "cross-check: without firewall the WAN would reach the client" ip netns exec inet ping -6 -c1 -W1 "$A"
in_box a fw4 restart >/dev/null 2>&1
deny "blocked again after restarting the firewall" C ca "http://[2001:db8::1]:8000/"
check "forwarding is on (blocking tests are meaningful)" sh -c "! grep -q 'forwarding is off' $T/a.log"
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
