# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# Gemeinsamer Aufbau für die Tests, wird von ihnen eingebunden.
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

# TOPO=kette: a - b - c - d, nur a und d haben Internet. Sonst: a = b doppelt verbunden.
BOXES="a b"; NS="a b ca cb wlan inet"
[ "${TOPO:-}" = kette ] && { BOXES="a b c d"; NS="a b c d ca cb cc cd inet inet2"; }
for ns in $NS; do ip netns add $ns; ip -n $ns link set lo up; done
link() { ip link add "$2" netns "$1" type veth peer name "$4" netns "$3"; }
for b in $BOXES; do link $b eth0 c$b eth0; done
link a mesh5g b mesh5g
link a eth1 inet eth0
if [ "${TOPO:-}" = kette ]; then
	link b mesh2g c mesh2g
	link c mesh5g d mesh5g
	link d eth1 inet2 eth0
else
	link a mesh2g b mesh2g
	link a ap5g wlan eth0
	ip -n b link add eth1 type dummy
fi
for c in $NS; do
	case $c in ?) continue;; esac
	ip -n $c link set eth0 up
	case $c in inet*)
		ip -n $c addr add 198.51.100.1/24 dev eth0
		ip -n $c addr add 2001:db8::1/64 dev eth0 nodad;;
	esac
done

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
if [ -d /sys/class/net/eth1 ]; then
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
else uci -q delete network.wan; uci -q delete network.wan6; fi
[ -d /sys/class/net/ap5g ] && uci add_list network.@device[0].ports=ap5g
uci commit
# Weiterleitung einschalten wie beim echten Start, sonst wären die Sperrtests wertlos
sysctl -e -p /etc/sysctl.d/10-default.conf >/dev/null 2>&1
[ "$(cat /proc/sys/net/ipv6/conf/all/forwarding)$(cat /proc/sys/net/ipv4/ip_forward)" = 11 ] || echo "Weiterleitung ist aus"
ubusd & sleep 1
netifd & sleep 4
fw4 start
while :; do yggbox-dns fd79:6762:6f78::1 br-lan 5; sleep 1; done &
odhcpd & rpcd &
uhttpd -f -h /www -p '[::]:80' -u /ubus -x /cgi-bin -T 60 -t 60 &
wait
S
unpack() { # Image nach $T/<name> auspacken
	local b="$1" d
	mkdir "$T/$b"
	tar -xzf build/images/test-x86/*x86-64-generic-rootfs.tar.gz -C "$T/$b" --exclude='./dev/*' 2>/dev/null
	for d in null zero urandom random; do touch "$T/$b/dev/$d"; mount --bind /dev/$d "$T/$b/dev/$d"; done
	mkdir -p "$T/$b/dev/net"; touch "$T/$b/dev/net/tun"; mount --bind /dev/net/tun "$T/$b/dev/net/tun"
	mount --rbind /proc "$T/$b/proc"
	# Eigene Programme und Seiten aus dem Arbeitsverzeichnis, dann muss man nicht jedes Mal neu bauen
	cp files/usr/sbin/* "$T/$b/usr/sbin/"
	cp -r files/usr/share "$T/$b/usr/"; cp -r files/www "$T/$b/"
}
for b in $BOXES; do
	unpack $b
	cp "$T/start.sh" "$T/$b/start.sh"
	ip netns exec $b sh -c "mount -t sysfs sysfs '$T/$b/sys' && exec chroot '$T/$b' /bin/sh /start.sh" >"$T/$b.log" 2>&1 &
done
ygg() { in_box "$1" yggdrasilctl -json -endpoint=unix:///tmp/yggdrasil/ygg.sock "$2"; }
wait_for() { local n=0; until "${@:2}" >/dev/null 2>&1; do n=$((n+1)); [ $n -gt $(( $1 * 2 )) ] && return 1; sleep 0.5; done; }
two_links() { local p; p="$(ygg a getpeers | grep -A1 '"remote"' | grep -B1 '"up": true')"; [[ $p == *mesh5g* && $p == *mesh2g* ]]; }
client_ip() { ip -n "$1" -6 addr show dev eth0 scope global | grep -oP 'inet6 \K3[0-9a-f]{2}:[0-9a-f:]+' | head -n1; }

summary() {
	if [ -n "${KEEP_LOG:-}" ] || [ $fail != 0 ]; then
		echo "--- Protokoll Box a"; grep -v '^$' "$T/a.log" | tail -n 40
		ygg a getpeers | head -n 60
		in_box a ip -6 route; in_box a ip -6 rule
	fi
	exit $fail
}
[ "${TOPO:-}" = kette ] && return 0
check "Boxen peeren über beide Meshes" wait_for 20 two_links
wait_for 15 sh -c "ip -n ca -6 addr show dev eth0 | grep -q 'inet6 3' && ip -n cb -6 addr show dev eth0 | grep -q 'inet6 3'"
A="$(client_ip ca)"; B="$(client_ip cb)"
BOXB="$(in_box b ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+' | head -n1)"
ADM=fd79:6762:6f78::1
echo "        Client a: $A  Client b: $B  Box b: $BOXB"
echo "        $(ygg a getpeers | grep -oE '"priority": [0-9]+' | sort | tr '\n' ' ')"
check "Clients erhalten Ygg-Adressen" [ -n "$A" -a -n "$B" ]
check "kein IPv4 im LAN" [ -z "$(ip -n a -4 addr show dev br-lan | grep inet)" ]
C() { ip netns exec "$1" curl -gsm 3 -o /dev/null "${@:2}"; }
wait_for 10 ip netns exec ca ping -6 -c1 -W1 "$B"
check "Client a erreicht Client b" ip netns exec ca ping -6 -c2 -W2 "$B"
