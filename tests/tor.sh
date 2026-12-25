#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Prüft Resolver und Tor gegen das echte Tor-Netz, braucht also Internet.
# Box a erreicht es nur über einen Proxy im Test-WAN. Jedes andere Paket am WAN
# wäre ein Leck und wird gezählt.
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
	counter leck { }
	chain c {
		type filter hook ingress device eth0 priority 0; policy accept;
		ether type arp accept
		icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit, mld2-listener-report } accept
		tcp dport 3128 accept
		counter name leck log prefix "leck "
	}
}
N
leaks() { ip netns exec inet nft list counter netdev t leck | grep -oE 'packets [0-9]+'; }
ip netns exec inet python3 "$H" forward 198.51.100.1 3128 "$PROXY" &
# Im Namespace gibt es nur root, sonst dieselbe Konfiguration wie auf der Box
grep -vE '^(User|Log) ' "$T/a/etc/yggbox/torrc" >"$T/a/tmp/torrc"
printf 'HTTPSProxy 198.51.100.1:3128\nLog notice stdout\n' >>"$T/a/tmp/torrc"
mkdir -p -m 0700 "$T/a/tmp/lib/tor"
start_tor() { in_box a tor -f /tmp/torrc >"$T/tor.log" 2>&1 & }
start_tor
Q() { ip netns exec "$1" python3 "$H" query "${@:2}"; }
is() { local d="$1" want="$2" got; got="$("${@:3}")"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (erhalten: $got)"; fi; }
VIRT='^0 fd79:6762:746f:'
# web <name> <curl-Argumente>: wie ein Browser, Name über die Box auflösen und abrufen
web() {
	local host="$1" port="$2" a; a="$(Q ca $ADM "$host")"; a="${a#0 }"
	ip netns exec ca curl -sm 40 --resolve "$host:$port:[$a]" "${@:3}"
}

is "IPv4-Adressen gibt es nicht" '^0$' Q ca $ADM github.com A
is "ipv4only.arpa bleibt leer" '^3$' Q ca $ADM ipv4only.arpa
is "lokale Namen verlassen die Box nicht" '^3$' Q ca $ADM drucker.lan
is "Steuerzeichen im Namen werden abgelehnt" '^3$' Q ca $ADM $'a\r\nquit.org'

# Namen im Ygg-Netz, ohne Tor
ip netns exec cb python3 "$H" mdns laptop "$B" 2001:db8::bad &
ip netns exec cb python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
sleep 2
ZONE="$(python3 -c 'import base64,ipaddress,sys;print(base64.b32encode(ipaddress.ip_address(sys.argv[1]).packed).decode().rstrip("=").lower())' "$BOXB").meshname"
echo "        Box b: $ZONE"
is "Name der Box b" "^0 $BOXB\$" Q ca $ADM "$ZONE"
is "laptop hinter Box b, nur mit Ygg-Adresse" "^0 $B\$" Q ca $ADM "laptop.$ZONE"
is "derselbe Name aus dem eigenen LAN" "^0 $B\$" Q cb $ADM "laptop.$ZONE"
is "unbekanntes Gerät hinter Box b" '^3$' Q ca $ADM "fehlt.$ZONE"
is "Box b löst für Fremde nichts anderes auf" '^5$' Q ca "$BOXB" example.org

check "Tor verbindet sich" wait_for 60 grep -q 'Bootstrapped 100' "$T/tor.log"
is "nur per IPv4 erreichbarer Name bekommt virtuelle Adresse" "$VIRT" Q ca $ADM github.com
is "derselbe Name behält seine Adresse" "$(Q ca $ADM github.com)" Q ca $ADM github.com
is "fremder DNS-Server wird umgeleitet" "$VIRT" Q ca 2001:4860:4860::8888 example.org
is "öffentlicher Name mit Ygg-Adresse bleibt direkt" '^0 301:abcd::1$' Q ca $ADM 301-abcd--1.sslip.io
is "unbekannter Name" '^3$' Q ca $ADM gibt-es-nicht.example.org
is "github.com ist über Tor abrufbar" '^301$' web github.com 80 -o /dev/null -w '%{http_code}' http://github.com/
box_tor() { for _ in 1 2 3; do in_box a curl -qfsSL -m 25 --proto =https --proxy socks5h://127.0.0.1:9050 https://check.torproject.org/api/ip && return; done; }
is "Box lädt selbst über Tor, wie yggbox-update" '"IsTor":true' box_tor
is "das Ziel sieht einen Tor-Exit" '"IsTor":true' web check.torproject.org 443 https://check.torproject.org/api/ip
ONION=duckduckgogg42xjoc72x3sjasowoarfbgcmvfimaftt6twagswzczad.onion
# curl weigert sich bei .onion, deshalb direkt zur virtuellen Adresse
o="$(Q ca $ADM $ONION)"
is ".onion bekommt virtuelle Adresse" "$VIRT" echo "$o"
onion() {
	local i r
	for i in 1 2 3; do # Verbindungen zu .onion scheitern im Tor-Netz gelegentlich
		r="$(ip netns exec ca curl -gsm 30 -o /dev/null -w '%{http_code} nach %{time_total} s %{errormsg}' -H "Host: $ONION" "http://[${o#0 }]/")"
		echo "        Versuch $i: $r" >&2
		[[ $r == [23]* ]] && break
	done
	echo "$r"
}
is ".onion ist abrufbar" '^[23]0[0-9] ' onion
is "feste IPv6-Adresse geht über Tor" '^[2-4][0-9][0-9]$' ip netns exec ca curl -gsm 30 -o /dev/null -w '%{http_code}' 'http://[2606:4700:4700::1111]/'
# Obergrenze im Test: 5 Namen
for n in a b c d e f g; do Q ca $ADM $n.sslip.io >/dev/null; Q ca $ADM www.wikipedia.org >/dev/null; done
is "verdrängter Name funktioniert wieder" '^301$' web github.com 80 -o /dev/null -w '%{http_code}' http://github.com/

echo "        RAM: $(for p in /proc/[0-9]*; do awk '/^Name/{n=$2}/^VmRSS/{if(n~/^(tor|yggdrasil|ucode|yggbox-dns)$/)printf "%s %d MB, ",n,$2/1024}' $p/status 2>/dev/null; done)"

# Neustart von Tor: alte Zuordnungen sind weg, neue müssen klappen
old="$(Q ca $ADM www.wikipedia.org)"
kill_tor() { local p; for p in /proc/[0-9]*; do [ "$(cat "$p/comm" 2>/dev/null)" = tor ] && kill "${p#/proc/}"; done; }
kill_tor; sleep 2
# Tors Einstiegsknoten überstehen einen Neustart der Box
in_box a /etc/init.d/yggbox-tor-state save
check "Tor-Zustand gesichert" grep -q '^Guard ' "$T/a/etc/yggbox/tor-state"
touch -d '1 hour ago' "$T/a/etc/yggbox/tor-state"; m1="$(stat -c %Y "$T/a/etc/yggbox/tor-state")"
in_box a /etc/init.d/yggbox-tor-state save
is "höchstens eine Sicherung am Tag" "^$m1\$" stat -c %Y "$T/a/etc/yggbox/tor-state"
touch -d '25 hours ago' "$T/a/etc/yggbox/tor-state"
in_box a /etc/init.d/yggbox-tor-state save
deny "nach einem Tag wird neu gesichert" [ -n "$(find "$T/a/etc/yggbox/tor-state" -mmin +60)" ]
deny "ohne Tor keine Verbindung zu Namen" C ca --resolve "x:80:[${old#0 }]" http://x/
deny "ohne Tor keine Verbindung zu Adressen" C ca 'http://[2606:4700:4700::1111]/'
is "ohne Tor keine Auflösung" '^2$|keine' Q ca $ADM www.debian.org
start_tor
check "Tor verbindet sich erneut" wait_for 60 grep -q 'Bootstrapped 100' "$T/tor.log"
is "nach Neustart wieder abrufbar" '^30[0-9]$' web www.wikipedia.org 80 -o /dev/null -w '%{http_code}' http://www.wikipedia.org/
is "kein einziges Paket am Proxy vorbei ins WAN" '^packets 0$' leaks
[ $fail = 0 ] || { grep -vE 'Bootstrapped [0-9]{1,2}%' "$T/tor.log" | tail -n 15; }
summary
