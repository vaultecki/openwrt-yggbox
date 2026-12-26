#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Yggdrasil starts slowly, as on a cold boot with a busy CPU. Found and described by Plasmoid77,
# https://github.com/Plasmoid77/Yggdrasil-OpenWRT. Needs no internet. Each box is one case:
#   a  device appears late                            b  the same with the original script
#   c  original script, but with yggbox-gate          d  the first start hangs completely
H="$(dirname "$(readlink -f "$0")")/helper.py"
TOPO=chain
declare -A FIRST=([a]=4 [b]=4 [c]=4 [d]=600)
prepare() {
	local p="$T/$1/usr/sbin/yggdrasil"
	mv "$p" "$p.real"
	# Only the first start of the daemon is slow, not the queries for address and key
	cat >"$p" <<-S
		#!/bin/sh
		case "\$*" in *-address*|*-subnet*|*-genconf*) ;; *)
			[ -e /tmp/started ] || { touch /tmp/started; sleep ${FIRST[$1]}; };;
		esac
		exec /usr/sbin/yggdrasil.real "\$@"
	S
	chmod +x "$p"
	case $1 in b|c) # without waiting for the device
		sed -i '/while \[ ! -d "\/sys\/class\/net/,/^	done$/d' "$T/$1/lib/netifd/proto/yggdrasil.sh"
		! grep -q 'did not appear' "$T/$1/lib/netifd/proto/yggdrasil.sh" || echo "FAIL    original script not restored";;
	esac
}
. "$(dirname "$(readlink -f "$0")")/lib.sh"
state() { in_box "$1" ubus call network.interface.ygg status | python3 -c '
import json, sys
s = json.load(sys.stdin)
print("up" if s["up"] and s.get("ipv6-prefix") else "pending" if s["pending"] else "down")'; }
is_state() { [ "$(state "$1")" = "$2" ]; }
has_ip() { [ -n "$(client_ip "$1")" ]; }
mkdir -p "$T/c/tmp/lib/tor"
in_box c yggbox-gate 1 >"$T/c.gate" 2>&1 &

check "device appears late: the interface comes up all the same" wait_for 25 is_state a up
check "its client gets a Ygg address" wait_for 15 has_ip ca
check "cross-check: with the original script it stays pending" is_state b pending
check "although Yggdrasil is running" wait_for 5 sh -c "ip -n b -6 addr show dev ygg | grep -q 'inet6 2'"
deny "and its client has no Ygg address" has_ip cb
check "start hangs completely: netifd starts over" wait_for 50 is_state d up
check "its client gets a Ygg address" wait_for 15 has_ip cd
check "original script: yggbox-gate frees the interface" wait_for 60 is_state c up
check "and says so" grep -q 'interface is stuck' "$T/c.gate"
check "its client gets a Ygg address" wait_for 15 has_ip cc
check "only once" [ "$(grep -c 'interface is stuck' "$T/c.gate")" = 1 ]
check "cross-check: without yggbox-gate it is still pending" is_state b pending

in_box a sh -c 'uci -q batch <<-U
	set network.t1=yggdrasil_ygg_peer
	set network.t1.address="tls://192.0.2.1:1?key=00"
	set network.t2=yggdrasil_ygg_peer
	set network.t2.address="tls://192.0.2.2:1"
	set network.t3=yggdrasil_ygg_peer
	set network.t3.address="tls://192.0.2.3:1?maxbackoff=5m"
	commit network
U
ubus call network reload; ubus call network.interface.ygg down; ubus call network.interface.ygg up'
wait_for 20 is_state a up
peers="$(python3 -c 'import json,sys; print(*json.load(open(sys.argv[1]))["Peers"])' "$T/a/tmp/yggdrasil/ygg.conf")"
check "unreachable peers are tried again after a minute at most" [ "$peers" = "tls://192.0.2.1:1?key=00&maxbackoff=1m tls://192.0.2.2:1?maxbackoff=1m tls://192.0.2.3:1?maxbackoff=5m" ]
check "Yggdrasil accepts that" wait_for 10 sh -c "[ \$(ip netns exec a chroot $T/a /usr/sbin/yggdrasilctl -json -endpoint=unix:///tmp/yggdrasil/ygg.sock getpeers | grep -c 192.0.2.) = 3 ]"
[ $fail = 0 ] || { echo "$peers"; for b in a c d; do echo "--- $b"; tail -n 15 "$T/$b.log"; done; cat "$T/c.gate"; }
exit $fail
