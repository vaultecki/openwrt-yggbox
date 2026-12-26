#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# An ordinary client moves between two boxes without noticing, as they use the same Wi-Fi name: it
# keeps its addresses and routes from the previous box. Needs no internet.
TOPO=switch
. "$(dirname "$(readlink -f "$0")")/lib.sh"
H=tests/helper.py
has_ip() { [ -n "$(client_ip "$1")" ]; }
wait_for 20 has_ip ca; wait_for 20 has_ip cb
# Stands in for Tor, says which box it is
for b in a b; do
	mkdir "$T/www$b"; echo "box $b" >"$T/www$b/index.html"
	ip netns exec $b python3 -m http.server --bind :: --directory "$T/www$b" 9040 >/dev/null 2>&1 &
	ip netns exec c$b python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
done
A="$(client_ip ca)"; B="$(client_ip cb)"
link b ap5g lap eth0
ip -n b link set dev ap5g master br-lan up; ip -n lap link set dev eth0 up
move() { ip -n "$1" link set dev ap5g netns "$2"; ip -n "$2" link set dev ap5g master br-lan up; }
wait_for 10 has_ip lap
OLD="$(client_ip lap)"
get() { ip netns exec lap curl -gsm 2 "${@:2}" 'http://[2606:4700::1]/' | grep -qx "box $1"; }
always() { local i; for i in $(seq 12); do get "$@" || return 1; sleep 1; done; } # the old router was tried again every few seconds
web() { ip netns exec lap curl -gsm 2 -o /dev/null "http://[$1]:8000/"; }
dns() { ip netns exec lap timeout 3 python3 $H query fd79:6762:6f78::1 printer.lan; }
wait_for 20 ip netns exec ca ping -6 -c1 -W1 "$B"
check "before: internet, through box b" get b
check "before: client a" web "$A"
new_ip() { [ "$(ip -n lap -6 addr show dev eth0 scope global | grep -c 'inet6 3')" = 2 ]; }

move b a
check "moved to box a: DNS" wait_for 3 dns
check "internet, with the address from box b" wait_for 3 get a --interface "$OLD"
check "address in the new network" wait_for 10 new_ip
check "internet does not drop out" always a
check "not with the old address either" always a --interface "$OLD"
check "client a" wait_for 5 web "$A"
check "only one router" [ "$(ip -n lap -6 route show default | grep -oE 'fe80::[0-9a-f:]+' | sort -u | wc -l)" = 1 ]
NEW="$(ip -n lap -6 addr show dev eth0 scope global | grep -oP 'inet6 \K3[0-9a-f:]+' | grep -vxF "$OLD")"

move a b
check "and back to box b: internet does not drop out" always b
check "with the address from box a" get b --interface "$NEW"
check "with the address from box b" get b --interface "$OLD"
life() { ip -n lap -6 addr show dev eth0 scope global | grep -oP 'valid_lft \K[0-9]+|preferred_lft \K[0-9]+' | sort -n | tail -n1; }
l="$(life)"; check "addresses expire after minutes ($l s)" [ "$l" -le 360 ]

# A made-up address in the LAN does not open a way into other networks
check "replies go to the LAN only" sh -c "ip -n b -6 route show table 7967 | grep -q '^200::/7 dev br-lan' && [ \$(ip -n b -6 route show table 7967 | wc -l) = 1 ]"
in_box b nft flush chain ip6 yggbox_tor moved_reply
deny "cross-check: without the mark there is no reply to the old address" get b --interface "$NEW"
[ $fail = 0 ] || { ip -n lap -6 addr; ip -n lap -6 route; in_box b ip -6 rule; in_box b nft list table ip6 yggbox_tor; }
summary
