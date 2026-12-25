#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# Zwei virtuelle yggboxen (a, b) mit echtem OpenWrt-Dateisystem in Namespaces.
# Zwei veth-Leitungen ersetzen die Meshes. Braucht kein root, aber vorher:
#   ./build.sh test-x86
# Nicht geprüft: WLAN, Radar, Bootvorgang, echte Hardware.
set -u
export LC_ALL=C
cd "$(dirname "$(readlink -f "$0")")/.."
if [ -z "${YGGBOX_NS:-}" ]; then
	PATH="$PATH:/usr/sbin:/usr/bin:/sbin:/bin" YGGBOX_NS=1 exec unshare -Urnmpf --kill-child --mount-proc "$0" "$@"
fi
# Alles liegt in einem tmpfs dieses Namespace und verschwindet mit ihm.
mount -t tmpfs tmpfs /run
mkdir -p /run/netns /run/yggbox
T=/run/yggbox
fail=0
ok() { echo "ok      $1"; }
bad() { echo "FEHLER  $1"; fail=1; }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
deny() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
in_box() { ip netns exec "$1" chroot "$T/$1" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin "${@:2}"; }

for ns in a b ca cb wlan inet; do ip netns add $ns; ip -n $ns link set lo up; done
link() { ip link add "$2" netns "$1" type veth peer name "$4" netns "$3"; }
link a mesh5g b mesh5g
link a mesh2g b mesh2g
link a eth0 ca eth0
link b eth0 cb eth0
link a ap5g wlan eth0
link a eth1 inet eth0
ip -n b link add eth1 type dummy
for c in ca cb wlan inet; do ip -n $c link set eth0 up; done
ip -n inet addr add 198.51.100.1/24 dev eth0
ip -n inet addr add 2001:db8::1/64 dev eth0 nodad

cat >"$T/start.sh" <<'S'
#!/bin/sh
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
mkdir -p /var/lock /var/run/ubus /var/log /var/etc /tmp/.uci /tmp/resolv.conf.d /run
board_detect; config_generate
cat >/etc/config/wireless <<'W'
config wifi-device 'radio0'
	option type 'mac80211'
	option band '2g'
	option htmode 'HE20'
config wifi-iface 'default_radio0'
	option device 'radio0'
config wifi-device 'radio1'
	option type 'mac80211'
	option band '5g'
	option htmode 'HE80'
config wifi-iface 'default_radio1'
	option device 'radio1'
W
sed -i "s/^PEERS=.*/PEERS=''/" /etc/yggbox/build.conf
cd /etc/uci-defaults
for f in 90-yggbox 91-yggbox-wlan; do ( . ./$f ) || echo "uci-defaults $f fehlgeschlagen"; done
uci commit
mv /etc/config/wireless /tmp/wireless.fertig
uci set network.mesh5g.device=mesh5g
uci set network.mesh2g.device=mesh2g
uci set network.wan=interface
uci set network.wan.device=eth1
uci set network.wan.proto=static
uci set network.wan.ipaddr=198.51.100.2/24
uci set network.wan.gateway=198.51.100.1
uci set network.wan6=interface
uci set network.wan6.device=eth1
uci set network.wan6.proto=static
uci set network.wan6.ip6addr=2001:db8::2/64
uci set network.wan6.ip6gw=2001:db8::1
[ -d /sys/class/net/ap5g ] && uci add_list network.@device[0].ports=ap5g
uci commit
# Weiterleitung einschalten wie beim echten Start, sonst wären die Sperrtests wertlos
sysctl -e -p /etc/sysctl.d/10-default.conf >/dev/null 2>&1
[ "$(cat /proc/sys/net/ipv6/conf/all/forwarding)$(cat /proc/sys/net/ipv4/ip_forward)" = 11 ] || echo "Weiterleitung ist aus"
ubusd & sleep 1
netifd & sleep 4
fw4 start
odhcpd & uhttpd -f -h /www -p '[::]:80' &
wait
S
for b in a b; do
	mkdir "$T/$b"
	tar -xzf build/images/test-x86/*x86-64-generic-rootfs.tar.gz -C "$T/$b" --exclude='./dev/*' 2>/dev/null
	for d in null zero urandom random; do touch "$T/$b/dev/$d"; mount --bind /dev/$d "$T/$b/dev/$d"; done
	mkdir -p "$T/$b/dev/net"; touch "$T/$b/dev/net/tun"; mount --bind /dev/net/tun "$T/$b/dev/net/tun"
	mount --rbind /proc "$T/$b/proc"
	cp "$T/start.sh" "$T/$b/start.sh"
	ip netns exec $b sh -c "mount -t sysfs sysfs '$T/$b/sys' && exec chroot '$T/$b' /bin/sh /start.sh" >"$T/$b.log" 2>&1 &
done
ygg() { in_box "$1" yggdrasilctl -json -endpoint=unix:///tmp/yggdrasil/ygg.sock "$2"; }
wait_for() { local n=0; until "${@:2}" >/dev/null 2>&1; do n=$((n+1)); [ $n -gt $(( $1 * 2 )) ] && return 1; sleep 0.5; done; }
two_links() { local p; p="$(ygg a getpeers | grep -A1 '"remote"' | grep -B1 '"up": true')"; [[ $p == *mesh5g* && $p == *mesh2g* ]]; }
client_ip() { ip -n "$1" -6 addr show dev eth0 scope global | grep -oE '3[0-9a-f]{2}:[0-9a-f:]+' | head -n1; }

check "Boxen peeren über beide Meshes" wait_for 20 two_links
wait_for 15 sh -c "ip -n ca -6 addr show dev eth0 | grep -q 'inet6 3' && ip -n cb -6 addr show dev eth0 | grep -q 'inet6 3'"
A="$(client_ip ca)"; B="$(client_ip cb)"
BOXB="$(in_box b ip -6 addr show dev ygg | grep -oE '2[0-9a-f]{2}:[0-9a-f:]+' | head -n1)"
ADM=fd79:6762:6f78::1
echo "        Client a: $A  Client b: $B  Box b: $BOXB"
echo "        $(ygg a getpeers | grep -oE '"priority": [0-9]+' | sort | tr '\n' ' ')"
check "Clients erhalten Ygg-Adressen" [ -n "$A" -a -n "$B" ]
check "kein IPv4 im LAN" [ -z "$(ip -n a -4 addr show dev br-lan | grep inet)" ]
C() { ip netns exec "$1" curl -gsm 3 -o /dev/null "${@:2}"; }
wait_for 10 ip netns exec ca ping -6 -c1 -W1 "$B"
check "Client a erreicht Client b" ip netns exec ca ping -6 -c2 -W2 "$B"
ip netns exec cb python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
ip netns exec inet python3 -m http.server --bind :: 8000 >/dev/null 2>&1 &
sleep 1
check "Dienst auf Client b ist von a aus erreichbar" C ca "http://[$B]:8000/"
check "Box b antwortet auf Ping" ip netns exec ca ping -6 -c1 -W2 "$BOXB"
deny "Verwaltung von Box b über Yggdrasil gesperrt" C ca "http://[$BOXB]/"
check "Verwaltung per Kabel erreichbar" C ca "http://[$ADM]/"
check "Client im WLAN erreicht die Box" ip netns exec wlan ping -6 -c1 -W2 "$ADM"
deny "Verwaltung aus dem WLAN gesperrt" C wlan "http://[$ADM]/"
check "Box a selbst erreicht das WAN (Gegenprobe)" in_box a uclient-fetch -qO /dev/null "http://[2001:db8::1]:8000/"
deny "Client kommt nicht direkt ins WAN (IPv6)" C ca "http://[2001:db8::1]:8000/"
# Client, der sich selbst IPv4 gibt und die Box als Router benutzt
ip -n ca addr add 192.168.1.5/24 dev eth0
ip -n ca route add default via 192.168.1.1
ip -n ca neigh replace 192.168.1.1 lladdr "$(ip netns exec a cat /sys/class/net/br-lan/address)" dev eth0
ip -n a route add 192.168.1.0/24 dev br-lan
ip -n inet route add 192.168.1.0/24 via 198.51.100.2
deny "Client kommt nicht direkt ins WAN (IPv4)" C ca "http://198.51.100.1:8000/"
ip -n inet -6 route add 300::/8 via 2001:db8::2
deny "WAN erreicht Clients nicht" ip netns exec inet ping -6 -c1 -W1 "$A"

summary() {
	if [ -n "${KEEP_LOG:-}" ] || [ $fail != 0 ]; then
		echo "--- Protokoll Box a"; grep -v '^$' "$T/a.log" | tail -n 40
		ygg a getpeers | head -n 60
		in_box a ip -6 route; in_box a ip -6 rule
	fi
	exit $fail
}
# Gegenprobe: Mit geöffneter Firewall müssen dieselben Verbindungen klappen
ip netns exec a nft insert rule inet fw4 forward accept
check "Gegenprobe: ohne Firewall käme der Client ins WAN (IPv6)" C ca "http://[2001:db8::1]:8000/"
check "Gegenprobe: ohne Firewall käme der Client ins WAN (IPv4)" C ca "http://198.51.100.1:8000/"
check "Gegenprobe: ohne Firewall käme das WAN zum Client" ip netns exec inet ping -6 -c1 -W1 "$A"
in_box a fw4 restart >/dev/null 2>&1
deny "Sperre nach Firewall-Neustart wieder aktiv" C ca "http://[2001:db8::1]:8000/"
check "Weiterleitung ist an (Sperrtests aussagekräftig)" sh -c "! grep -q 'Weiterleitung ist aus' $T/a.log"
# Ohne Grundverbindung sagen die Sperr- und Ausfalltests nichts aus
[ $fail = 0 ] || summary

sent() { ip netns exec a cat /sys/class/net/$1/statistics/tx_bytes 2>/dev/null; }
load() {
	local b5 b2; b5=$(sent mesh5g); b2=$(sent mesh2g)
	ip netns exec ca ping -6 -c20 -i0.02 -s1200 "$B" >/dev/null
	d5=$(( $(sent mesh5g)-b5 )); d2=$(( $(sent mesh2g)-b2 ))
}
lost() { grep -oE '[0-9]+ packets transmitted, [0-9]+ received' "$T/ping.log"; }
load; check "Verkehr nutzt 5 GHz ($d5 gegen $d2 Byte)" [ $d5 -gt $((d2*3)) ]
# Funkausfall: Leitung bleibt da, Pakete verschwinden
drop() { ip netns exec "$1" nft "add table netdev t; add chain netdev t c { type filter hook ingress device mesh5g priority 0; policy drop; }"; }
ip netns exec ca ping -6 -D -i0.2 -w 9 "$B" >"$T/ping.log" 2>&1 &
p=$!
sleep 2; drop a; drop b; wait $p
gap="$(grep 'bytes from' "$T/ping.log" | sed 's/^\[\([0-9.]*\)\].*/\1/' | awk 'p&&$1-p>m{m=$1-p}{p=$1}END{printf "%.1f",m}')"
echo "        $(lost)"
check "5 GHz fällt aus: weiter über 2,4 GHz, Lücke ${gap} s" ip netns exec ca ping -6 -c1 -W2 "$B"
for b in a b; do ip netns exec $b nft delete table netdev t; done
wait_for 20 two_links; load
check "zurück auf 5 GHz ($d5 gegen $d2 Byte)" [ $d5 -gt $((d2*3)) ]
summary
