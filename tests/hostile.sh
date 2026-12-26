#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Box c among a lying neighbour (b), a real gateway (d), greedy clients and a Tor that hangs.
# b and d are small imitations here, and so is Tor. Needs no internet.
H="$(dirname "$(readlink -f "$0")")/helper.py"
TOPO=chain
. "$(dirname "$(readlink -f "$0")")/lib.sh"
ADM=fd79:6762:6f78::1
is() { local d="$1" want="$2" got; got="$("${@:3}" 2>&1)"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (got: $got)"; fi; }
st() { python3 -c 'import json,sys
s=json.load(open(sys.argv[1]));print(eval(sys.argv[2],{"s":s}))' "$T/c/tmp/yggbox/status" "$1" 2>/dev/null; }
is_st() { [ "$(st "$1")" = "$2" ]; }
Q() { ip netns exec "$1" python3 "$H" query $ADM "$2"; }

echo liar >"$T/b.mode"; echo quiet >"$T/d.mode"; echo fine >"$T/tor.mode"
for b in b d; do ip netns exec $b python3 "$H" neighbour "$T/$b.mode" & done
mkdir -p "$T/c/tmp/lib/tor"
ip netns exec c python3 "$H" fake_tor "$T/c/tmp/lib/tor/control" "$T/tor.mode" "$T/tor.log" &
printf '#!/bin/sh\necho restart >>/tmp/restarted\n' >"$T/c/etc/init.d/tor"
printf '#!/bin/sh\n' >"$T/c/etc/init.d/yggbox-ntp"
# A second device in the LAN of c
ip netns add cx; ip -n cc link add mv0 type macvlan link eth0 2>/dev/null || ip -n cc link add link eth0 name mv0 type macvlan mode bridge
ip -n cc link set mv0 netns cx; ip -n cx link set lo up; ip -n cx link set mv0 up
wait_for 30 sh -c "ip -n d -6 addr show dev ygg | grep -q 'inet6 2'"
D="$(in_box d ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+' | head -n1)"
in_box c yggbox-gate 1 10 >"$T/c.gate" 2>&1 &
started=$SECONDS

# --- Resolver ---
# Until all addresses are there, each query could come from another one, unknown to the box
for c in cc cx; do wait_for 20 sh -c "ip -n $c -6 addr show scope global -tentative | grep -c 'inet6 [f3]' | grep -q 2"; done
check "names resolve" wait_for 20 sh -c "ip netns exec cc python3 $H query $ADM good.example | grep -q '^0 fd79:6762:746f:'"
check "for the second device as well" wait_for 20 sh -c "ip netns exec cx python3 $H query $ADM good.example | grep -q '^0 fd79:6762:746f:'"
sleep 1
ip netns exec cc python3 "$H" names $ADM slow%.example 220 0.005
is "one device with 220 slow names does not block the other" '^0 fd79:6762:746f:' Q cx fresh1.example
is "but itself, until they are done" '^2$' Q cc fresh2.example
sleep 9
CCP="$(client_ip cc | cut -d: -f1-4)"
n="$(ip netns exec cc python3 "$H" many $ADM "$CCP" 100)"
check "always new addresses do not help either ($n of 100 rejected)" [ "$n" -ge 50 ]
is "the other one still gets answers" '^0 fd79:6762:746f:' Q cx fresh3.example
sleep 10 # until the slow names have timed out
n="$(ip netns exec cx python3 "$H" flood $ADM quick.lan 1000)"
check "flood from one device is limited ($n of 1000 answered)" [ "$n" -gt 100 -a "$n" -lt 500 ]
is "the other one still gets answers" '^3$' Q cc other.lan
rss() { for p in $(pgrep -f 'ucode /usr/sbin/yggbox-dns'); do [ "$(readlink /proc/$p/root)" = "$T/c" ] && awk '/^VmHWM/{print $2}' /proc/$p/status; done | sort -n | tail -n1; }
before="$(rss)"
ip netns exec c nft delete table bridge yggbox
ip netns exec cx python3 "$H" names $ADM slowsame.example 100000
sleep 1; after="$(rss)"
check "even without that limit, 100000 equal queries take no memory ($before -> $after kB)" [ $((after - before)) -lt 2000 ]
in_box c fw4 restart >/dev/null 2>&1

# --- Choosing a gateway ---
[ $((SECONDS - started)) -ge 20 ] || sleep $((20 - SECONDS + started))
is "invented gateways are not used, not shown and not passed on" '^None \[\]$' st '"%s %s" % (s["current"], s["gates"])'
deny "not even tried" grep -q 'Tor through' "$T/c.gate"
check "cross-check: the liar is a neighbour" [ "$(st 'len(s["neighbours"])')" = 2 ]
echo gateway >"$T/d.mode"
check "the real one is found among them" wait_for 20 is_st 's["current"]' "$D"
check "and works" wait_for 10 is_st 's["connected"]' True

# --- Tor sends, but nothing comes back ---
echo silent >"$T/tor.mode"; from="$(wc -l <"$T/tor.log")"
check "failure is noticed, 10 minutes break" wait_for 45 grep -q "$D .*for 10 min" "$T/c.gate"
check "there is no other one, so it is tried again. Next break 20 minutes" wait_for 45 grep -q "$D .*for 20 min" "$T/c.gate"
gaps="$(tail -n +$((from + 1)) "$T/tor.log" | awk '/EXTEND/ { if (last) print $1 - last; last = $1 }' | sort -n | head -n1)"
check "at most one new circuit in 15 s (${gaps:-only one})" [ "${gaps:-15}" -ge 14 ]
echo fine >"$T/tor.mode"
check "works again" wait_for 20 is_st 's["connected"]' True

# --- Tor hangs ---
echo frozen >"$T/tor.mode"; s=$SECONDS
is "resolver gives up on it" '^2|no reply$' Q cc new1.example
is "and still answers everything else" '^3$' Q cc other.lan
check "Tor is restarted" wait_for 45 [ -s "$T/c/tmp/restarted" ]
echo "        after $((SECONDS - s)) s"
deny "nothing crashed" grep -q "Segmentation" "$T/c.log"
echo fine >"$T/tor.mode"
check "works again" wait_for 30 is_st 's["connected"]' True
is "resolver as well" '^0 fd79:6762:746f:' Q cc new2.example
check "restarted only once" [ "$(wc -l <"$T/c/tmp/restarted")" = 1 ]
[ $fail = 0 ] || { cat "$T/c.gate" "$T/tor.log" | tail -n 60; tail -n 15 "$T/c.log"; }
exit $fail
