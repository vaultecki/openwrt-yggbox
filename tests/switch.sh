#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Two boxes with their WAN ports on the switch of a building, and a server with an ordinary
# Yggdrasil on the same switch. No mesh, no internet, not even DHCP. Needs no internet.
TOPO=switch
. "$(dirname "$(readlink -f "$0")")/lib.sh"
# The server runs Yggdrasil with its default settings
srv() { ip netns exec srv chroot "$T/a" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin "$@"; }
wait_for 10 test -d "$T/a/tmp/yggdrasil"
srv yggdrasil -genconf -json | python3 -c '
import json, sys
c = json.load(sys.stdin); c["AdminListen"] = "unix:///tmp/srv.sock"; c["IfName"] = "ygg"; json.dump(c, sys.stdout)' >"$T/a/tmp/srv.conf"
srv yggdrasil -useconffile /tmp/srv.conf >"$T/srv.log" 2>&1 &
SRV="$(srv yggdrasil -useconffile /tmp/srv.conf -address)"
ip netns exec srv python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
addr() { ygg "$1" getself | grep -oP '"address": "\K[^"]+'; }
up() { [ -n "$(addr "$1")" ]; }
wait_for 20 up a; wait_for 20 up b
BOXA="$(addr a)"; BOXB="$(addr b)"
# has <box> <address> <path>: connected to this neighbour by cable, 5g or 2g
status() { in_box "$1" ubus call yggbox status; }
has() { status "$1" | python3 -c '
import json, sys
b = {x["address"]: x["links"] for x in json.load(sys.stdin)["boxes"]}
sys.exit(sys.argv[2] not in b.get(sys.argv[1], {}))' "$2" "$3"; }
ping6() { ip netns exec "$1" ping -6 -c2 -W2 "$2"; }
web() { ip netns exec "$1" curl -gsm 5 -o /dev/null "http://[$2]:8000/"; }

check "boxes find each other over their WAN ports" wait_for 30 has a "$BOXB" cable
check "box a finds the server" wait_for 20 has a "$SRV" cable
check "box b finds the server" wait_for 20 has b "$SRV" cable
check "the WAN really has no IPv4 address" [ -z "$(ip -n a -4 addr show dev eth1 | grep inet)" ]
check "neighbours do not count as public peers" [ "$(status a | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["peers"]))')" = 0 ]
wait_for 15 sh -c "ip -n ca -6 addr show dev eth0 | grep -q 'inet6 3' && ip -n cb -6 addr show dev eth0 | grep -q 'inet6 3'"
A="$(client_ip ca)"; B="$(client_ip cb)"
echo "        client a: $A  client b: $B  server: $SRV"
wait_for 15 ping6 ca "$B"
check "client a reaches client b" ping6 ca "$B"
check "client a reaches the server" web ca "$SRV"
check "client b reaches the server" web cb "$SRV"
check "the server reaches client a" ping6 srv "$A"

# What the switch sees of the box
LL="$(ip -n a -6 addr show dev eth1 scope link | grep -oP 'inet6 \K[^/]+')"
tcp() { ip netns exec srv python3 -c 'import socket,sys; s = socket.socket(socket.AF_INET6); s.settimeout(2); s.connect((sys.argv[1], int(sys.argv[2]), 0, socket.if_nametoindex("eth0")))' "$LL" "$1"; }
check "the switch reaches the peering port" tcp 9002
deny "but not the web interface" tcp 80
in_box a nft insert rule inet fw4 input iifname eth1 accept
check "cross-check: with the firewall open it would" tcp 80
in_box a fw4 restart
deny "closed again" tcp 80

# Both paths to the same box
link a mesh5g b mesh5g
moved() { # KB that box a sends over a device while client a talks to client b
	local n; n="$(ip -n a -s -j link show dev "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["stats64"]["tx"]["bytes"])')"
	ip netns exec ca ping -6 -q -c 200 -i 0.01 -s 1200 "$B" >/dev/null
	echo $(( ($(ip -n a -s -j link show dev "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["stats64"]["tx"]["bytes"])') - n) / 1024 ))
}
check "the mesh is found as well" wait_for 30 has a "$BOXB" 5g
sleep 2
m="$(moved mesh5g)"; check "traffic stays on the cable ($m KB by mesh)" [ "$m" -lt 50 ]
ip -n sw link set dev port_a down
check "cable unplugged: the mesh takes over" wait_for 30 ping6 ca "$B"
m="$(moved mesh5g)"; check "traffic goes over the mesh ($m KB)" [ "$m" -gt 200 ]
ip -n sw link set dev port_a up
ip -n a link del mesh5g
check "and back to the cable" wait_for 40 has a "$BOXB" cable

for b in a b; do
	in_box $b sh -c 'uci delete firewall.ygb_wan_ygg_discovery; uci delete firewall.ygb_wan_ygg_peering; uci commit; fw4 restart; ifdown ygg; sleep 1; ifup ygg'
done
wait_for 20 up a; wait_for 20 up b; sleep 12
deny "cross-check: without the firewall rules boxes do not find each other" has a "$BOXB" cable
[ $fail = 0 ] || { status a; tail -n 20 "$T/srv.log"; }
summary
