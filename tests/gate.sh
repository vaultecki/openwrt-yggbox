#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Tor und Uhrzeit für Boxen ohne Internet. Vier Boxen in einer Kette, a - b - c - d,
# nur a und d haben einen Anschluss. Braucht Internet, Aufbau wie tests/tor.sh.
# Aufruf: tests/gate.sh [weg|anschluss], a verschwindet am Ende ganz oder verliert
# nur sein Internet.
H="$(dirname "$(readlink -f "$0")")/helper.py"
if [ -z "${YGGBOX_NS:-}" ]; then
	PROXY="$(mktemp -u)"; export PROXY
	python3 "$H" proxy "$PROXY" & proxy=$!
	PATH="$PATH:/usr/sbin:/usr/bin:/sbin:/bin" YGGBOX_NS=1 unshare -Urnmpf --kill-child --mount-proc "$0" "$@"
	rc=$?
	kill $proxy; unlink "$PROXY"
	exit $rc
fi
TOPO=kette
. "$(dirname "$(readlink -f "$0")")/lib.sh"
is() { local d="$1" want="$2" got; got="$("${@:3}" 2>&1)"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (erhalten: $got)"; fi; }
ADM=fd79:6762:6f78::1
# Beim ersten Fehler sofort den Zustand aller Boxen zeigen
bad() {
	echo "FEHLER  $1"
	[ $fail = 0 ] && for b in $BOXES; do
		echo "--- $b nach $SECONDS s"; cat "$T/$b/tmp/yggbox/status"; tail -n 15 "$T/$b.gate"
		grep -vE 'Bootstrapped [0-9]{1,2}%|public address' "$T/$b.tor" | tail -n 5
	done
	fail=1
}
for i in inet inet2; do
	ip netns exec $i python3 "$H" forward 198.51.100.1 3128 "$PROXY" &
	ip netns exec $i python3 "$H" transparent "$PROXY" &
	# IPv6 ins Internet klar ablehnen statt verschlucken, sonst wartet Tor lange
	ip netns exec $i sh -c 'echo 1 >/proc/sys/net/ipv6/conf/all/forwarding'
	ip netns exec $i nft 'table ip n { chain p { type nat hook prerouting priority -100; ip daddr != 198.51.100.0/24 tcp dport 1-65535 redirect to :3129; }; }'
done
for b in $BOXES; do
	grep -vE '^(User|Log) ' "$T/$b/etc/yggbox/torrc" >"$T/$b/tmp/torrc"
	echo 'Log notice stdout' >>"$T/$b/tmp/torrc"
	# Einstellung eines Betreibers, die muss yggbox-gate beibehalten
	[ $b = d ] && echo 'HTTPSProxy 198.51.100.1:3128' >>"$T/$b/tmp/torrc"
	mkdir -p -m 0700 "$T/$b/tmp/lib/tor"
	# Die Uhr darf im Namespace niemand stellen. ntpd ohne Quelle verteilt die lokale Zeit.
	printf '#!/bin/sh\necho "ntp $(cat /tmp/yggbox/ntp)" >>/tmp/ntp.log\n' >"$T/$b/etc/init.d/yggbox-ntp"
	in_box $b ntpd -n -l >/dev/null 2>&1 &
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

check "a bietet Zugang an" wait_for 100 is_st a 's["serving"]' True
check "d bietet Zugang an" wait_for 100 is_st d 's["serving"]' True
# Erst jetzt, sonst hinge es vom Zufall ab, welchen Zugang c zuerst findet
gate b; gate c
check "b nutzt die nahe Box a" wait_for 40 is_st b 's["current"]' "$AA"
check "c nutzt die nahe Box d" wait_for 40 is_st c 's["current"]' "$AD"
check "c kennt auch a, zwei Sprünge entfernt" wait_for 40 is_st c '[g["hops"] for g in s["gates"] if g["address"]=="'$AA'"]' '[2]'
check "Box b hat keinen Anschluss" is_st b 's["wan"]' False
check "Tor auf b verbunden" wait_for 60 is_st b 's["connected"]' True
check "Tor auf c verbunden" wait_for 60 is_st c 's["connected"]' True

web() {
	local a; a="$(ip netns exec "$1" python3 "$H" query $ADM check.torproject.org)"
	# Durchs echte Tor-Netz bleibt ein einzelner Abruf auch mal hängen
	for _ in 1 2 3; do
		ip netns exec "$1" curl -sm 20 --resolve "check.torproject.org:443:[${a#0 }]" https://check.torproject.org/api/ip && return
		echo "Abruf ohne Antwort, neuer Versuch"
	done
}
is "Client an c surft über Tor" '"IsTor":true' web cc
speed() {
	local a; a="$(ip netns exec "$1" python3 "$H" query $ADM speed.cloudflare.com)"
	ip netns exec "$1" curl -sm 30 --resolve "speed.cloudflare.com:443:[${a#0 }]" -o /dev/null -w '%{size_download}' 'https://speed.cloudflare.com/__down?bytes=5000000'
}
is "5 MB kommen vollständig durch den Proxy" '^5000000$' speed cc

is "Proxy verbindet nicht zu beliebigen Zielen" '403' ip netns exec cc python3 "$H" connect "$AA" 198.51.100.1:3128
is "Proxy löst keine Namen auf" '403' ip netns exec cc python3 "$H" connect "$AA" example.org:443

is "c bekommt die Uhrzeit von beiden Zugängen" "$AD $AA" cat "$T/c/tmp/yggbox/ntp"
is "Zeitserver von a ist über Yggdrasil erreichbar" 'stratum [1-9] abweichung -?[01]$' ip netns exec cc python3 "$H" ntp "$AA"
ntp_c() { timeout 8 ip netns exec c chroot "$T/c" /usr/sbin/ntpd -n -d -w -p "$AA"; }
is "ntpd auf c kann a als Quelle nutzen" "reply from $AA" ntp_c
is "fremde Zeitserver beantwortet die Box selbst" 'stratum [1-9] abweichung -?[01]$' ip netns exec cc python3 "$H" ntp 2001:db8::123
is "Box kündigt sich per DHCPv6 als Zeitserver an" "$ADM" ip netns exec cc python3 "$H" dhcpv6

# Ausfälle fallen erst auf, wenn jemand Tor benutzt
for c in cb cc; do (while :; do web $c; sleep 2; done >/dev/null 2>&1) & done
# d antwortet noch, aber sein Proxy ist kaputt: c muss das selbst merken
ip netns exec d nft insert rule inet fw4 input tcp dport 9055 drop
check "Proxy von d kaputt: c wechselt zu a" wait_for 90 is_st c 's["current"]' "$AA"
check "Tor auf c wieder verbunden" wait_for 60 is_st c 's["connected"]' True
is "Client an c surft weiter" '"IsTor":true' web cc
ip netns exec d nft flush chain inet fw4 input; ip netns exec d nft add rule inet fw4 input accept
if [ "${1:-weg}" = weg ]; then
	ip -n a link set mesh5g down
	check "a verschwindet: b wechselt zu d" wait_for 70 is_st b 's["current"]' "$AD"
else
	(while :; do web ca; sleep 2; done >/dev/null 2>&1) &
	ip netns exec inet nft 'table inet tot { chain i { type filter hook input priority -200; drop; }; }'
	check "Internet an a fällt aus: a nutzt d" wait_for 100 is_st a 's["current"]' "$AD"
	check "a bietet keinen Zugang mehr an" is_st a 's["serving"]' False
	check "a holt auch die Uhrzeit von d" wait_for 10 grep -q "$AD" "$T/a/tmp/yggbox/ntp"
	check "b wechselt ebenfalls zu d" wait_for 70 is_st b 's["current"]' "$AD"
fi
check "Tor auf b wieder verbunden" wait_for 60 is_st b 's["connected"]' True
echo "        RAM: $(for p in /proc/[0-9]*; do awk '/^Name/{n=$2}/^VmRSS/{if(n~/^yggbox/)printf "%s %d MB, ",n,$2/1024}' $p/status 2>/dev/null; done)"
exit $fail
