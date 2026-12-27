#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Tor and time for boxes without internet. Four boxes in a chain, a - b - c - d, only
# a and d have an internet connection. Needs internet, setup as in tests/tor.sh.
# Usage: tests/gate.sh [gone|uplink|clock]. At the end a disappears completely (gone) or only
# loses its internet connection (uplink). With clock, a hands out a wrong time instead.
H="$(dirname "$(readlink -f "$0")")/helper.py"
if [ -z "${YGGBOX_NS:-}" ]; then
	PROXY="$(mktemp -u)"; export PROXY
	python3 "$H" proxy "$PROXY" & proxy=$!
	PATH="$PATH:/usr/sbin:/usr/bin:/sbin:/bin" YGGBOX_NS=1 unshare -Urnmpf --kill-child --mount-proc "$0" "$@"
	rc=$?
	kill $proxy; unlink "$PROXY"
	exit $rc
fi
TOPO=chain
MODE="${1:-gone}"
. "$(dirname "$(readlink -f "$0")")/lib.sh"
is() { local d="$1" want="$2" got; got="$("${@:3}" 2>&1)"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (got: $got)"; fi; }
ADM=fd79:6762:6f78::1
# On the first failure, show the state of all boxes right away
bad() {
	echo "FAIL    $1"
	[ $fail = 0 ] && for b in $BOXES; do
		echo "--- $b after $SECONDS s"; cat "$T/$b/tmp/yggbox/status"; tail -n 15 "$T/$b.gate"
		grep -vE 'Bootstrapped [0-9]{1,2}%|public address' "$T/$b.tor" | tail -n 5
		ygg "$b" getpeers | grep -E '"(remote|up|address)"'; in_box "$b" ip -6 addr show dev ygg | grep inet6
		in_box "$b" ubus call network.interface.ygg status | grep -A3 ipv6-address
	done
	fail=1
}
if [ "$MODE" = clock ]; then
	command -v gcc >/dev/null || { echo "This test needs gcc"; exit 1; }
	YEARS=$((3 * 365 * 86400)); DAYS=$((20 * 86400))
	set_offset() { python3 -c 'import struct,sys;open(sys.argv[1],"wb").write(struct.pack("<q",int(sys.argv[2])))' "$1" "$2"; }
	offset() { python3 -c 'import struct,sys;print(struct.unpack("<q",open(sys.argv[1],"rb").read())[0])' "$T/$1/tmp/clock"; }
	for name in clock lie; do
		gcc -shared -fPIC -O2 -ffreestanding -fno-stack-protector -nostdlib -DCLOCK="\"/tmp/$name\"" -o "$T/$name.so" "$(dirname "$H")/clock.c" || exit 1
	done
	for b in $BOXES; do cp "$T/clock.so" "$T/lie.so" "$T/$b/tmp/"; set_offset "$T/$b/tmp/clock" 0; done
	set_offset "$T/a/tmp/lie" $YEARS
	# b last worked 20 days ago, and its clock is completely wrong
	set_offset "$T/b/tmp/clock" -$YEARS
	touch -d '20 days ago' "$T/b/etc/yggbox/tor-state"
	PRELOAD=/tmp/clock.so
fi
for i in inet inet2; do
	ip netns exec $i python3 "$H" forward 198.51.100.1 3128 "$PROXY" &
	ip netns exec $i python3 "$H" transparent "$PROXY" &
	# Reject IPv6 to the internet clearly instead of dropping it, otherwise Tor waits a long time
	ip netns exec $i sh -c 'echo 1 >/proc/sys/net/ipv6/conf/all/forwarding'
	ip netns exec $i nft 'table ip n { chain p { type nat hook prerouting priority -100; ip daddr != 198.51.100.0/24 tcp dport 1-65535 redirect to :3129; }; }'
done
for b in $BOXES; do
	grep -vE '^(User|Log) ' "$T/$b/etc/yggbox/torrc" >"$T/$b/tmp/torrc"
	echo 'Log notice stdout' >>"$T/$b/tmp/torrc"
	# An operator's setting that yggbox-gate has to keep
	[ $b = d ] && echo 'HTTPSProxy 198.51.100.1:3128' >>"$T/$b/tmp/torrc"
	# As yggbox-gate would do without a gateway. It starts late on b and c
	case $b in b|c) echo 'DisableNetwork 1' >>"$T/$b/tmp/torrc";; esac
	mkdir -p -m 0700 "$T/$b/tmp/lib/tor"
	# Nobody may set the clock in the namespace. ntpd without a source serves the local time.
	printf '#!/bin/sh\necho "ntp $(cat /tmp/yggbox/ntp)" >>/tmp/ntp.log\n' >"$T/$b/etc/init.d/yggbox-ntp"
	PRELOAD="$([ "$MODE$b" = clocka ] && echo /tmp/lie.so || echo "${PRELOAD:-}")" in_box $b ntpd -n -l >/dev/null 2>&1 &
	echo 'PidFile /tmp/tor.pid' >>"$T/$b/tmp/torrc"
	# Only for restarting, there is no procd here
	printf '#!/bin/sh\nkill $(cat /tmp/tor.pid); sleep 2\ntor -f /tmp/torrc >>/tmp/tor.log 2>&1 &\n' >"$T/$b/etc/init.d/tor"
	in_box $b tor -f /tmp/torrc >"$T/$b.tor" 2>&1 &
done
gate() { in_box $1 yggbox-gate 1 25 >"$T/$1.gate" 2>&1 & }
gate a; gate d
st() { python3 -c 'import json,sys
s=json.load(open(sys.argv[1]));print(eval(sys.argv[2],{"s":s}))' "$T/$1/tmp/yggbox/status" "$2" 2>/dev/null; }
is_st() { [ "$(st "$1" "$2")" = "$3" ]; }
addr() { in_box "$1" ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+' | head -n1; }
wait_for 20 [ -S "$T/d/tmp/yggdrasil/ygg.sock" ]; 
AA="$(addr a)"; AD="$(addr d)"; echo "        a: $AA  d: $AD"

check "a offers a gateway" wait_for 100 is_st a 's["serving"]' True
check "d offers a gateway" wait_for 100 is_st d 's["serving"]' True
# Only now, otherwise it would be random which gateway c finds first
gate b
if [ "$MODE" = clock ]; then
	about() { local o; o="$(offset "$1")"; [ $((o - $2)) -lt 14400 ] && [ $((o - $2)) -gt -14400 ]; }
	check "b tries the wrong time of a" wait_for 60 about b $YEARS
	check "Tor does not start with it, b finds the right time" wait_for 120 about b 0
	echo "        off by $(offset b) s"
	check "Tor on b connected" wait_for 60 is_st b 's["connected"]' True
	is "b no longer uses a as a time server" '^$' cat "$T/b/tmp/yggbox/ntp"
	is "but still for Tor" "$AA" st b 's["current"]'
	gate c
	check "Tor on c connected" wait_for 60 is_st c 's["connected"]' True
	check "c never touched its clock, which was right" [ "$(offset c)" = 0 ]
	check "c trusts only the time of d" wait_for 40 sh -c "[ \"\$(cat $T/c/tmp/yggbox/ntp)\" = '$AD' ]"
	check "b now gets the time from d, three hops away" wait_for 60 sh -c "[ \"\$(cat $T/b/tmp/yggbox/ntp)\" = '$AD' ]"
	# A wrong time while everything is running
	set_offset "$T/c/tmp/clock" -$DAYS
	check "clock of c is corrected during operation" wait_for 40 about c 0
	set_offset "$T/c/tmp/clock" $DAYS
	check "also when it is ahead" wait_for 100 about c 0
	check "Tor on c connected again" wait_for 60 is_st c 's["connected"]' True
	exit $fail
fi
gate c
check "b uses the nearby box a" wait_for 40 is_st b 's["current"]' "$AA"
check "c uses the nearby box d" wait_for 40 is_st c 's["current"]' "$AD"
check "c also knows a, two hops away" wait_for 40 is_st c '[g["hops"] for g in s["gates"] if g["address"]=="'$AA'"]' '[2]'
check "box b has no internet connection" is_st b 's["wan"]' False
check "Tor on b connected" wait_for 60 is_st b 's["connected"]' True
check "Tor on c connected" wait_for 60 is_st c 's["connected"]' True

web() {
	local a; a="$(ip netns exec "$1" python3 "$H" query $ADM check.torproject.org)"
	# Through the real Tor network, a single request may get stuck
	for _ in 1 2 3; do
		ip netns exec "$1" curl -sm 20 --resolve "check.torproject.org:443:[${a#0 }]" https://check.torproject.org/api/ip && return
		echo "no reply, trying again"
	done
}
is "client at c surfs over Tor" '"IsTor":true' web cc
speed() { # the beginning of a large file, from a server that does not lock out Tor
	local a h=downloads.openwrt.org; a="$(ip netns exec "$1" python3 "$H" query $ADM $h)"
	ip netns exec "$1" curl -sm 40 -r 0-4999999 --resolve "$h:443:[${a#0 }]" -o /dev/null -w '%{size_download}' \
		"https://$h/releases/25.12.7/targets/mediatek/filogic/openwrt-imagebuilder-25.12.7-mediatek-filogic.Linux-x86_64.tar.zst"
}
is "5 MB arrive completely through the proxy" '^5000000$' speed cc

is "proxy does not connect to arbitrary targets" '403' ip netns exec cc python3 "$H" connect "$AA" 198.51.100.1:3128
is "proxy does not resolve names" '403' ip netns exec cc python3 "$H" connect "$AA" example.org:443

CC="$(client_ip cc)"; CC2="$(python3 -c 'import ipaddress,sys;print(ipaddress.ip_address(sys.argv[1])+1)' "$CC")"
ip -n cc addr add "$CC2/64" dev eth0 nodad; sleep 1
# c may be using a itself, those connections count as well
is "proxy keeps at most 12 connections per node, even from two addresses" '^([4-9]|1[0-2])$' ip netns exec cc python3 "$H" hold "$AA" 20 "$CC" "$CC2"
is "c gets the time from both gateways" "$AD $AA" cat "$T/c/tmp/yggbox/ntp"
is "time server of a is reachable over Yggdrasil" 'stratum [1-9] offset -?[01]$' ip netns exec cc python3 "$H" ntp "$AA"
ntp_c() { timeout 8 ip netns exec c chroot "$T/c" /usr/sbin/ntpd -n -d -w -p "$AA"; }
is "ntpd on c can use a as a source" "reply from $AA" ntp_c
is "the box itself answers for foreign time servers" 'stratum [1-9] offset -?[01]$' ip netns exec cc python3 "$H" ntp 2001:db8::123
is "box announces itself as time server by DHCPv6" "$ADM" ip netns exec cc python3 "$H" dhcpv6

# Failures only show when somebody uses Tor
for c in cb cc; do (while :; do web $c; sleep 2; done >/dev/null 2>&1) & done
# d still answers, but its proxy is broken: c has to notice by itself
ip netns exec d nft insert rule inet fw4 input tcp dport 9055 drop
check "proxy of d broken: c switches to a" wait_for 90 is_st c 's["current"]' "$AA"
check "Tor on c connected again" wait_for 60 is_st c 's["connected"]' True
is "client at c keeps surfing" '"IsTor":true' web cc
ip netns exec d nft flush chain inet fw4 input; ip netns exec d nft add rule inet fw4 input accept
if [ "$MODE" = gone ]; then
	ip -n a link set mesh5g down
	check "a disappears: b switches to d" wait_for 70 is_st b 's["current"]' "$AD"
else
	(while :; do web ca; sleep 2; done >/dev/null 2>&1) &
	ip netns exec inet nft 'table inet tot { chain i { type filter hook input priority -200; drop; }; }'
	check "internet at a fails: a uses d" wait_for 100 is_st a 's["current"]' "$AD"
	check "a no longer offers a gateway" is_st a 's["serving"]' False
	check "a also gets the time from d" wait_for 10 grep -q "$AD" "$T/a/tmp/yggbox/ntp"
	check "b switches to d as well" wait_for 70 is_st b 's["current"]' "$AD"
fi
check "Tor on b connected again" wait_for 60 is_st b 's["connected"]' True
echo "        RAM: $(for p in /proc/[0-9]*; do awk '/^Name/{n=$2}/^VmRSS/{if(n~/^yggbox/)printf "%s %d MB, ",n,$2/1024}' $p/status 2>/dev/null; done)"
exit $fail
