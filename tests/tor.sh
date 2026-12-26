#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Tests resolver and Tor against the real Tor network, so it needs internet.
# Box a reaches it only through a proxy in the test WAN. Any other packet on the WAN
# would be a leak and is counted.
H="$(dirname "$(readlink -f "$0")")/helper.py"
if [ -z "${YGGBOX_NS:-}" ]; then
	PROXY="$(mktemp -u)"; export PROXY
	python3 "$H" proxy "$PROXY" & proxy=$!
	PATH="$PATH:/usr/sbin:/usr/bin:/sbin:/bin" YGGBOX_NS=1 unshare -Urnmpf --kill-child --mount-proc "$0" "$@"
	rc=$?
	kill $proxy; unlink "$PROXY"
	exit $rc
fi
. "$(dirname "$(readlink -f "$0")")/lib.sh"
[ $fail = 0 ] || summary

ip netns exec inet nft -f - <<'N'
table netdev t {
	counter leak { }
	chain c {
		type filter hook ingress device eth0 priority 0; policy accept;
		ether type arp accept
		icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit, mld2-listener-report } accept
		ip6 saddr fe80::/10 ip6 daddr ff02::114 udp dport 9001 accept comment "Yggdrasil looks for neighbours"
		tcp dport 3128 accept
		counter name leak log prefix "leak "
	}
}
N
leaks() { ip netns exec inet nft list counter netdev t leak | grep -oE 'packets [0-9]+'; }
ip netns exec inet python3 "$H" forward 198.51.100.1 3128 "$PROXY" &
# The namespace only has root, otherwise the same configuration as on the box
grep -vE '^(User|Log) ' "$T/a/etc/yggbox/torrc" >"$T/a/tmp/torrc"
printf 'HTTPSProxy 198.51.100.1:3128\nLog notice stdout\n' >>"$T/a/tmp/torrc"
mkdir -p -m 0700 "$T/a/tmp/lib/tor"
start_tor() { in_box a tor -f /tmp/torrc >"$T/tor.log" 2>&1 & }
start_tor
Q() { ip netns exec "$1" python3 "$H" query "${@:2}"; }
is() { local d="$1" want="$2" got; got="$("${@:3}")"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (got: $got)"; fi; }
VIRT='^0 fd79:6762:746f:'
# web <name> <port> <curl arguments>: like a browser, resolve the name at the box and fetch
web() {
	local host="$1" port="$2" a; a="$(Q ca $ADM "$host")"; a="${a#0 }"
	ip netns exec ca curl -sm 40 --resolve "$host:$port:[$a]" "${@:3}"
}

is "there are no IPv4 addresses" '^0$' Q ca $ADM github.com A
is "ipv4only.arpa stays empty" '^3$' Q ca $ADM ipv4only.arpa
is "local names do not leave the box" '^3$' Q ca $ADM printer.lan
is "control characters in names are rejected" '^3$' Q ca $ADM $'a\r\nquit.org'

# Names in the Ygg network, without Tor
ip netns exec cb python3 "$H" mdns laptop "$B" 2001:db8::bad &
ip netns exec cb python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
sleep 2
ZONE="$(python3 -c 'import base64,ipaddress,sys;print(base64.b32encode(ipaddress.ip_address(sys.argv[1]).packed).decode().rstrip("=").lower())' "$BOXB").meshname"
echo "        box b: $ZONE"
is "name of box b" "^0 $BOXB\$" Q ca $ADM "$ZONE"
is "laptop behind box b, with its Ygg address only" "^0 $B\$" Q ca $ADM "laptop.$ZONE"
is "the same name from its own LAN" "^0 $B\$" Q cb $ADM "laptop.$ZONE"
is "unknown device behind box b" '^3$' Q ca $ADM "missing.$ZONE"
is "box b resolves nothing else for strangers" '^5$' Q ca "$BOXB" example.org

check "Tor connects" wait_for 60 grep -q 'Bootstrapped 100' "$T/tor.log"
is "IPv4-only name gets a virtual address" "$VIRT" Q ca $ADM github.com
is "the same name keeps its address" "$(Q ca $ADM github.com)" Q ca $ADM github.com
is "foreign DNS server is redirected" "$VIRT" Q ca 2001:4860:4860::8888 example.org
is "public name with a Ygg address stays direct" '^0 301:abcd::1$' Q ca $ADM 301-abcd--1.sslip.io
is "unknown name" '^3$' Q ca $ADM does-not-exist.example.org
is "github.com can be fetched over Tor" '^301$' web github.com 80 -o /dev/null -w '%{http_code}' http://github.com/
box_tor() { for _ in 1 2 3; do in_box a curl -qfsSL -m 25 --proto =https --proxy socks5h://127.0.0.1:9050 https://check.torproject.org/api/ip && return; done; }
is "box itself downloads over Tor, like yggbox-update" '"IsTor":true' box_tor
is "the target sees a Tor exit" '"IsTor":true' web check.torproject.org 443 https://check.torproject.org/api/ip
ONION=duckduckgogg42xjoc72x3sjasowoarfbgcmvfimaftt6twagswzczad.onion
# curl refuses .onion, so go to the virtual address directly
o="$(Q ca $ADM $ONION)"
is ".onion gets a virtual address" "$VIRT" echo "$o"
onion() {
	local i r
	for i in 1 2 3; do # connections to .onion fail now and then in the Tor network
		r="$(ip netns exec ca curl -gsm 30 -o /dev/null -w '%{http_code} after %{time_total} s %{errormsg}' -H "Host: $ONION" "http://[${o#0 }]/")"
		echo "        attempt $i: $r" >&2
		[[ $r == [23]* ]] && break
	done
	echo "$r"
}
is ".onion can be fetched" '^[23]0[0-9] ' onion
is "fixed IPv6 address goes over Tor" '^[2-4][0-9][0-9]$' ip netns exec ca curl -gsm 30 -o /dev/null -w '%{http_code}' 'http://[2606:4700:4700::1111]/'
# Limit in the test: 5 names
for n in a b c d e f g; do Q ca $ADM $n.sslip.io >/dev/null; Q ca $ADM www.wikipedia.org >/dev/null; done
is "displaced name works again" '^301$' web github.com 80 -o /dev/null -w '%{http_code}' http://github.com/

echo "        RAM: $(for p in /proc/[0-9]*; do awk '/^Name/{n=$2}/^VmRSS/{if(n~/^(tor|yggdrasil|ucode|yggbox-dns)$/)printf "%s %d MB, ",n,$2/1024}' $p/status 2>/dev/null; done)"

# Restart of Tor: old mappings are gone, new ones have to work
old="$(Q ca $ADM www.wikipedia.org)"
kill_tor() { local p; for p in /proc/[0-9]*; do [ "$(cat "$p/comm" 2>/dev/null)" = tor ] && kill "${p#/proc/}"; done; }
kill_tor; sleep 2
# Tor's entry guards survive a restart of the box
in_box a /etc/init.d/yggbox-tor-state save
check "Tor state saved" grep -q '^Guard ' "$T/a/etc/yggbox/tor-state"
touch -d '1 hour ago' "$T/a/etc/yggbox/tor-state"; m1="$(stat -c %Y "$T/a/etc/yggbox/tor-state")"
in_box a /etc/init.d/yggbox-tor-state save
is "at most one save per day" "^$m1\$" stat -c %Y "$T/a/etc/yggbox/tor-state"
touch -d '25 hours ago' "$T/a/etc/yggbox/tor-state"
in_box a /etc/init.d/yggbox-tor-state save
deny "saved again after one day" [ -n "$(find "$T/a/etc/yggbox/tor-state" -mmin +60)" ]
deny "without Tor no connection to names" C ca --resolve "x:80:[${old#0 }]" http://x/
deny "without Tor no connection to addresses" C ca 'http://[2606:4700:4700::1111]/'
is "without Tor no name resolution" '^2$|no reply' Q ca $ADM www.debian.org
start_tor
check "Tor connects again" wait_for 60 grep -q 'Bootstrapped 100' "$T/tor.log"
is "can be fetched again after the restart" '^30[0-9]$' web www.wikipedia.org 80 -o /dev/null -w '%{http_code}' http://www.wikipedia.org/
is "not a single packet into the WAN past the proxy" '^packets 0$' leaks
[ $fail = 0 ] || { grep -vE 'Bootstrapped [0-9]{1,2}%' "$T/tor.log" | tail -n 15; }
summary
