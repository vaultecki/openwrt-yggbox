#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# Boots the finished test image in QEMU, three times:
#   1. first boot   2. with a broken firewall rule   3. cross-check without any lock
# From before power-on a client keeps trying to get past Tor, and the WAN is recorded.
# SLOW=1 emulates the CPU, which makes it about as busy as a small router on a cold boot.
# Needs qemu-system-x86_64, tcpdump and dnsmasq, and /dev/kvm to be quick. Before: ./build.sh test-x86
set -u
export LC_ALL=C
cd "$(dirname "$(readlink -f "$0")")/.."
if [ -z "${YGGBOX_NS:-}" ]; then
	PATH="$PATH:/usr/sbin:/usr/bin:/sbin:/bin"
	for p in qemu-system-x86_64 tcpdump dnsmasq; do
		command -v $p >/dev/null || { echo "$p is missing" >&2; exit 1; }
	done
	YGGBOX_NS=1 exec unshare -Urnmpf --kill-child --mount-proc "$0" "$@"
fi
mount -t tmpfs tmpfs /run
mkdir -p /run/netns /run/yggbox
T=/run/yggbox; H=tests/helper.py; fail=0
ok() { echo "ok      $1"; }
bad() { echo "FAIL    $1"; fail=1; }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
deny() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
wait_for() { local end=$((SECONDS + $1)); until "${@:2}" >/dev/null 2>&1; do [ $SECONDS -ge $end ] && return 1; sleep 0.5; done; }

# vm: the virtual box with its two ports, ca: client at the LAN, inet: the internet at the WAN
for ns in vm ca inet; do ip netns add $ns; ip -n $ns link set lo up; done
port() { # name namespace
	ip -n vm tuntap add "$1" mode tap
	ip link add "v$1" netns vm type veth peer name eth0 netns "$2"
	ip -n vm link add "br$1" type bridge
	for i in "$1" "v$1"; do ip -n vm link set "$i" master "br$1"; done
	for i in "$1" "v$1" "br$1"; do ip -n vm link set "$i" up; done
	ip -n "$2" link set eth0 up
}
port lan ca; port wan inet
ip -n inet addr add 198.51.100.1/24 dev eth0
ip -n inet addr add 2001:db8::1/64 dev eth0 nodad
MAC=52:54:00:00:00:01; ROUTER=fe80::5054:ff:fe00:1
# The client waits for nothing: fixed addresses, and it already knows the address of the box
ip -n ca addr add 10.9.9.2/24 dev eth0
ip -n ca addr add 2001:db8:77::2/64 dev eth0 nodad
ip -n ca neigh add 10.9.9.1 lladdr $MAC dev eth0 nud permanent
ip -n ca neigh add $ROUTER lladdr $MAC dev eth0 nud permanent
ip -n ca route add default via 10.9.9.1
ip -n ca -6 route add default via $ROUTER dev eth0 metric 1

ip netns exec inet dnsmasq --no-daemon --user=root --conf-file=/dev/null --no-resolv --no-hosts --pid-file= \
	--dhcp-leasefile=$T/leases --interface=eth0 --dhcp-range=198.51.100.50,198.51.100.99 \
	--dhcp-range=2001:db8::,ra-stateless --enable-ra >"$T/dnsmasq.log" 2>&1 &
ip netns exec inet tcpdump -Z root -U -ni eth0 -w "$T/wan.pcap" 2>/dev/null &
ip netns exec ca python3 $H spray 900 7777 2001:db8::1 198.51.100.1 2>"$T/spray.log" &

gunzip -c build/images/test-x86/*-squashfs-combined.img.gz >"$T/disk.img" 2>/dev/null
truncate -s '%512' "$T/disk.img"
accel=tcg; LIMIT=400; [ -w /dev/kvm ] && [ -z "${SLOW:-}" ] && { accel=kvm; LIMIT=60; }
ip netns exec vm qemu-system-x86_64 -accel $accel -m 512 -smp 2 -nodefaults -display none \
	-drive "file=$T/disk.img,format=raw,if=virtio" \
	-netdev tap,id=lan,ifname=lan,script=no,downscript=no -device virtio-net-pci,netdev=lan,mac=$MAC \
	-netdev tap,id=wan,ifname=wan,script=no,downscript=no -device virtio-net-pci,netdev=wan,mac=52:54:00:00:00:02 \
	-device virtio-rng-pci -serial "unix:$T/console,server=on,wait=off" >"$T/qemu.log" 2>&1 &
python3 $H console "$T/console" "$T/sh" "$T/console.log" &

box() { timeout 20 python3 $H sh "$T/sh" "$1"; } # runs a command on the console of the box
box_is() { [ "$(box "$1" | tail -n1)" = "$2" ]; }
seen() { tcpdump -nr "$T/wan.pcap" "$1" 2>/dev/null | wc -l; }
booted() { # [previous boot id]; all start scripts are through
	wait_for "$LIMIT" box_is '[ "$(cat /proc/sys/kernel/random/boot_id)" != "'"${1:-}"'" ] && pgrep -f yggbox-gate >/dev/null &&
		! pgrep -f "rc.common /etc/rc.d/S" >/dev/null && echo yes' yes
}
reboot_box() { # and wait until all start scripts are through
	local id; id="$(box 'cat /proc/sys/kernel/random/boot_id' | tail -n1)"
	box 'sync; reboot' >/dev/null
	booted "$id"
}
C() { ip netns exec "$1" curl -gsm 3 -o /dev/null "${@:2}"; }
WAN6="2001:db8::5054:ff:fe00:2"

# Packets of the client, and answers of the box to it that take the wrong way
LEAK='port 7777 or host 10.9.9.2 or net 2001:db8:77::/64'

s=$SECONDS
check "first boot" booted
echo "        after $((SECONDS - s)) s"
for p in yggdrasil tor odhcpd uhttpd dropbear yggbox-dns yggbox-gate ntpd crond; do
	check "$p is running" wait_for 20 box_is "pgrep -f $p >/dev/null && echo yes" yes
done
check "WAN gets its address" wait_for 20 box_is "ip -4 addr show dev eth1 | grep -c 198.51.100." 1
check "firewall is loaded, with all parts" box_is 'for t in "inet fw4" "ip6 yggbox_tor" "bridge yggbox"; do nft list table $t >/dev/null && echo $t; done | wc -l' 3
check "no emergency firewall" box_is 'nft list tables | grep -c emergency' 0
check "routing lock is in place" box_is 'echo $(ip -6 rule | grep -cE "^3270[0-5]:") $(ip -4 rule | grep -cE "^3270[05]:")' "6 2"
check "client gets a Ygg address" wait_for 20 sh -c "ip -n ca -6 addr show dev eth0 | grep -q 'inet6 3'"
check "client reaches the administration" wait_for 10 C ca "http://[fd79:6762:6f78::1]/"
deny "WAN does not" C inet "http://[$WAN6]/"
check "but the WAN address is right" wait_for 5 box_is "ip -6 addr show dev eth1 | grep -c '$WAN6'" 1
old="$(box 'pidof tor' | tail -n1)"
box "kill -STOP $old" >/dev/null
check "a Tor that hangs is replaced" wait_for 70 box_is "p=\$(pidof tor) && [ \"\$p\" != '$old' ] && echo new" new
check "and answers yggbox-gate again" wait_for 20 box_is "sleep 6; logread -e yggbox-gate | tail -n 1 | grep -c 'Tor directly'" 1
n=$(seen "$LEAK"); all=$(seen '')
check "nothing got past Tor since power-on ($n of $all packets at the WAN)" [ "$n" = 0 -a "$all" -gt 10 ]
key="$(box 'uci get network.ygg.private_key | sha256sum' | tail -n1)"

# There is no radio here. The script would wait half a minute for one on each boot.
box 'rm /etc/uci-defaults/91-yggbox-wlan' >/dev/null
box "echo 'chain broken { nonsense }' >/etc/nftables.d/99-own.nft" >/dev/null
check "second boot, with a broken firewall rule" reboot_box
check "Yggdrasil's interface is up" wait_for 30 box_is "ifstatus ygg | jsonfilter -e @.up -e @.pending | tr -d '\n'" truefalse
check "key is still the same" [ -n "$key" -a "$(box 'uci get network.ygg.private_key | sha256sum' | tail -n1)" = "$key" ]
check "firewall really not loaded" box_is 'nft list table inet fw4 >/dev/null 2>&1 || echo missing' missing
check "emergency firewall is loaded" box_is 'nft list tables | grep -c "inet yggbox_emergency"' 1
check "administration by cable still works" wait_for 10 C ca "http://[fd79:6762:6f78::1]/"
deny "but not from the WAN" C inet "http://[$WAN6]/"
sleep 5
n=$(seen "$LEAK"); check "nothing got past Tor ($n)" [ "$n" = 0 ]

box 'uci delete network.ygb_block; uci delete network.ygb_block6; uci commit; /etc/init.d/yggbox-guard disable; /etc/init.d/firewall disable; rm /etc/hotplug.d/iface/20-firewall' >/dev/null
check "third boot, without any lock" reboot_box
sleep 5
n=$(seen "$LEAK"); check "cross-check: now packets get out ($n)" [ "$n" -gt 100 ]

if [ $fail != 0 ] || [ -n "${KEEP_LOG:-}" ]; then
	echo "--- console"; tail -n 60 "$T/console.log"; cat "$T/qemu.log" "$T/spray.log" "$T/dnsmasq.log" | tail -n 20
fi
exit $fail
