# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# Common setup for the tests, sourced by them.
# Two virtual yggboxes (a, b) with a real OpenWrt filesystem in namespaces.
# Two veth links replace the meshes. Needs no root, but first run:
#   ./build.sh test-x86
# Not tested: Wi-Fi, radar, real hardware. For the boot process see boot.sh.
set -u
export LC_ALL=C
cd "$(dirname "$(readlink -f "$0")")/.."
if [ -z "${YGGBOX_NS:-}" ]; then
	PATH="$PATH:/usr/sbin:/usr/bin:/sbin:/bin" YGGBOX_NS=1 exec unshare -Urnmpf --kill-child --mount-proc "$0" "$@"
fi
# Everything lives in a tmpfs of this namespace and disappears with it.
mount -t tmpfs tmpfs /run
mkdir -p /run/netns /run/yggbox
T=/run/yggbox
fail=0
ok() { echo "ok      $1"; }
bad() { echo "FAIL    $1"; fail=1; }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
deny() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
in_box() { ip netns exec "$1" chroot "$T/$1" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin ${PRELOAD:+LD_PRELOAD=$PRELOAD} "${@:2}"; }

# TOPO=chain: a - b - c - d, only a and d have internet.
# TOPO=switch: no mesh and no internet, but the WAN ports of a and b and a server (srv) share a switch.
#   nas and lap are not connected yet.
# Otherwise: a = b, connected twice.
BOXES="a b"; NS="a b ca cb wlan inet"
[ "${TOPO:-}" = chain ] && { BOXES="a b c d"; NS="a b c d ca cb cc cd inet inet2"; }
[ "${TOPO:-}" = switch ] && NS="a b ca cb srv sw nas lap"
for ns in $NS; do ip netns add $ns; ip -n $ns link set lo up; done
link() { ip link add "$2" netns "$1" type veth peer name "$4" netns "$3"; }
for b in $BOXES; do link $b eth0 c$b eth0; done
if [ "${TOPO:-}" = switch ]; then
	ip -n sw link add eth0 type bridge
	for c in a:eth1 b:eth1 srv:eth0; do
		link ${c%:*} ${c#*:} sw port_${c%:*}
		ip -n sw link set dev port_${c%:*} master eth0 up
	done
else
	link a mesh5g b mesh5g
	link a eth1 inet eth0
fi
if [ "${TOPO:-}" = chain ]; then
	link b mesh2g c mesh2g
	link c mesh5g d mesh5g
	link d eth1 inet2 eth0
elif [ "${TOPO:-}" != switch ]; then
	link a mesh2g b mesh2g
	link a ap5g wlan eth0
	ip -n b link add eth1 type dummy
fi
for c in $NS; do
	case $c in ?) continue;; esac
	case $c in nas|lap) continue;; esac     # connected by the test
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
if [ -e /switch ]; then # nobody hands out addresses there
uci set network.wan.proto=dhcp
uci set network.wan6.proto=dhcpv6
fi
else uci -q delete network.wan; uci -q delete network.wan6; fi
cd /etc/uci-defaults
for f in 90-yggbox 91-yggbox-wlan; do ( . ./$f ) || echo "uci-defaults $f failed"; done
uci commit
mv /etc/config/wireless /tmp/wireless.done
uci set network.mesh5g.device=mesh5g
uci set network.mesh2g.device=mesh2g
[ -d /sys/class/net/ap5g ] && uci add_list network.@device[0].ports=ap5g
uci commit
# Switch on forwarding as on a real boot, otherwise the blocking tests would be worthless
sysctl -e -p /etc/sysctl.d/10-default.conf >/dev/null 2>&1
[ "$(cat /proc/sys/net/ipv6/conf/all/forwarding)$(cat /proc/sys/net/ipv4/ip_forward)" = 11 ] || echo "forwarding is off"
ubusd & sleep 1
netifd & sleep 4
fw4 start
/etc/init.d/yggbox-guard check
while :; do yggbox-dns fd79:6762:6f78::1 br-lan 5; sleep 1; done &
odhcpd & rpcd &
uhttpd -f -h /www -p '[::]:80' -u /ubus -x /cgi-bin -T 60 -t 60 &
wait
S
unpack() { # unpack the image to $T/<name>
	local b="$1" d
	mkdir "$T/$b"
	tar -xzf build/images/test-x86/*x86-64-generic-rootfs.tar.gz -C "$T/$b" --exclude='./dev/*' 2>/dev/null
	for d in null zero urandom random; do touch "$T/$b/dev/$d"; mount --bind /dev/$d "$T/$b/dev/$d"; done
	mkdir -p "$T/$b/dev/net"; touch "$T/$b/dev/net/tun"; mount --bind /dev/net/tun "$T/$b/dev/net/tun"
	mount --rbind /proc "$T/$b/proc"
	# Our own programs and pages from the working directory, so there is no need to rebuild each time
	cp files/usr/sbin/* "$T/$b/usr/sbin/"
	cp files/etc/init.d/* "$T/$b/etc/init.d/"; cp files/etc/yggbox/* "$T/$b/etc/yggbox/"
	cp files/lib/netifd/proto/* "$T/$b/lib/netifd/proto/"
	cp -r files/usr/share "$T/$b/usr/"; cp -r files/www "$T/$b/"
	python3 -c 'import render, sys; render.write_translations(sys.argv[1])' "$T/$b/usr/lib/lua/luci/i18n"
}
for b in $BOXES; do
	unpack $b
	cp "$T/start.sh" "$T/$b/start.sh"
	[ "${TOPO:-}" != switch ] || touch "$T/$b/switch"
	! declare -F prepare >/dev/null || prepare "$b"   # changes by the test before the start
	ip netns exec $b sh -c "mount -t sysfs sysfs '$T/$b/sys' && exec chroot '$T/$b' /bin/sh /start.sh" >"$T/$b.log" 2>&1 &
done
ygg() { in_box "$1" yggdrasilctl -json -endpoint=unix:///tmp/yggdrasil/ygg.sock "$2"; }
wait_for() { local n=0; until "${@:2}" >/dev/null 2>&1; do n=$((n+1)); [ $n -gt $(( $1 * 2 )) ] && return 1; sleep 0.5; done; }
two_links() { local p; p="$(ygg a getpeers | grep -A1 '"remote"' | grep -B1 '"up": true')"; [[ $p == *mesh5g* && $p == *mesh2g* ]]; }
client_ip() { ip -n "$1" -6 addr show dev eth0 scope global | grep -oP 'inet6 \K3[0-9a-f]{2}:[0-9a-f:]+' | head -n1; }

summary() {
	if [ -n "${KEEP_LOG:-}" ] || [ $fail != 0 ]; then
		echo "--- Log of box a"; grep -v '^$' "$T/a.log" | tail -n 40
		ygg a getpeers | head -n 60
		in_box a ip -6 route; in_box a ip -6 rule
	fi
	exit $fail
}
[ -n "${TOPO:-}" ] && return 0
check "boxes peer over both meshes" wait_for 20 two_links
wait_for 15 sh -c "ip -n ca -6 addr show dev eth0 | grep -q 'inet6 3' && ip -n cb -6 addr show dev eth0 | grep -q 'inet6 3'"
A="$(client_ip ca)"; B="$(client_ip cb)"
BOXB="$(in_box b ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+' | head -n1)"
ADM=fd79:6762:6f78::1
echo "        client a: $A  client b: $B  box b: $BOXB"
echo "        $(ygg a getpeers | grep -oE '"priority": [0-9]+' | sort | tr '\n' ' ')"
check "clients get Ygg addresses" [ -n "$A" -a -n "$B" ]
check "no IPv4 in the LAN" [ -z "$(ip -n a -4 addr show dev br-lan | grep inet)" ]
C() { ip netns exec "$1" curl -gsm 3 -o /dev/null "${@:2}"; }
wait_for 10 ip netns exec ca ping -6 -c1 -W1 "$B"
check "client a reaches client b" ip netns exec ca ping -6 -c2 -W2 "$B"
