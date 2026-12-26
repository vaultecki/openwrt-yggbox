#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The WAN port of box b is connected to the LAN of box a. Needs no internet.
TOPO=switch
. "$(dirname "$(readlink -f "$0")")/lib.sh"
has_ip() { [ -n "$(client_ip "$1")" ]; }
ip -n sw link set dev port_a down
wait_for 20 has_ip ca; wait_for 20 has_ip cb
A="$(client_ip ca)"; B="$(client_ip cb)"
ip netns exec ca python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
ip netns exec cb python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
dns() { ip netns exec "$1" timeout 3 python3 tests/helper.py query fd79:6762:6f78::1 printer.lan; }
web() { ip netns exec "$1" curl -gsm 3 -o /dev/null "http://[$2]:8000/"; }
wan_ip() { ip -n b -6 addr show dev eth1 scope global | grep -q inet6; }
neighbour() { in_box b ubus call yggbox status | grep -q '"wan": {'; }
check "before: DNS at box b" dns cb

link a lan2 sw port_x
ip -n a link set dev lan2 master br-lan up; ip -n sw link set dev port_x master eth0 up
in_box b ifup wan6
check "box b finds box a" wait_for 30 neighbour
sleep 10
deny "box b takes no address from box a" wan_ip
check "nor a route to the internet" [ -z "$(ip -n b -6 route show default)" ]
check "DNS at box b still works" dns cb
check "and at box a" dns ca
check "client b reaches client a" wait_for 10 web cb "$A"
check "client a reaches client b" wait_for 10 web ca "$B"

in_box b sh -c 'uci delete firewall.ygb_wan_no_yggbox_ra; uci commit; fw4 restart; ifup wan6'
check "cross-check: without the rule it takes one" wait_for 20 wan_ip
sleep 2
deny "and loses DNS" dns cb

# Any other router at the WAN port is still accepted
in_box b sh -c 'cat /etc/yggbox/firewall >/etc/config/firewall; fw4 restart'
ip -n sw link set dev port_x down
ip -n b addr flush dev eth1 scope global
ip -n srv link set dev eth0 up; ip -n srv addr add 2001:db8:5::1/64 dev eth0 nodad
cat >"$T/ra.py" <<'P'
import socket, struct, sys
s = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_ICMPV6)
s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_HOPS, 255)
pio = struct.pack("!BBBBIII16s", 3, 4, 64, 0xc0, 600, 600, 0, socket.inet_pton(socket.AF_INET6, "2001:db8:5::"))
s.sendto(struct.pack("!BBHBBHII", 134, 0, 0, 64, 0, 600, 0, 0) + pio, ("ff02::1", 0, 0, socket.if_nametoindex("eth0")))
P
in_box b ifup wan6
other() { ip netns exec srv python3 "$T/ra.py"; sleep 1; ip -n b -6 addr show dev eth1 | grep -q 2001:db8:5:; }
check "an ordinary router is still accepted" wait_for 10 other
[ $fail = 0 ] || { ip -n b -6 addr; ip -n b -6 route; in_box b nft list chain inet fw4 input_wan; }
summary
