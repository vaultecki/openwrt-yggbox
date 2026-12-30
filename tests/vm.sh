# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# Boots the finished test image in QEMU, sourced by boot.sh and tether.sh.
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

# vm: the virtual box with its ports, ca: client at the LAN, inet: the internet at the WAN,
# phone: at the USB port, once a test plugs it in
for ns in vm ca inet phone; do ip netns add $ns; ip -n $ns link set lo up; done
port() { # name namespace
	ip -n vm tuntap add "$1" mode tap
	ip link add "v$1" netns vm type veth peer name eth0 netns "$2"
	ip -n vm link add "br$1" type bridge
	for i in "$1" "v$1"; do ip -n vm link set "$i" master "br$1"; done
	for i in "$1" "v$1" "br$1"; do ip -n vm link set "$i" up; done
	ip -n "$2" link set eth0 up
}
port lan ca; port wan inet; port usb phone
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
	--dhcp-range=2001:db8::,ra-stateless --enable-ra --address=/pool.ntp.org/198.51.100.1 --address=/pool.ntp.org/2001:db8::1 >"$T/dnsmasq.log" 2>&1 &
ip netns exec inet tcpdump -Z root -U -ni eth0 -w "$T/wan.pcap" 2>/dev/null &
ip netns exec ca python3 $H spray 900 7777 2001:db8::1 198.51.100.1 2>"$T/spray.log" &

gunzip -c build/images/test-x86/*-squashfs-combined.img.gz >"$T/disk.img" 2>/dev/null
truncate -s '%512' "$T/disk.img"
accel=tcg; LIMIT=400; [ -w /dev/kvm ] && [ -z "${SLOW:-}" ] && { accel=kvm; LIMIT=60; }
ip netns exec vm qemu-system-x86_64 -accel $accel -m 512 -smp 2 -nodefaults -display none \
	-drive "file=$T/disk.img,format=raw,if=virtio" \
	-netdev tap,id=lan,ifname=lan,script=no,downscript=no -device virtio-net-pci,netdev=lan,mac=$MAC \
	-netdev tap,id=wan,ifname=wan,script=no,downscript=no -device virtio-net-pci,netdev=wan,mac=52:54:00:00:00:02 \
	-netdev tap,id=usb,ifname=usb,script=no,downscript=no -device qemu-xhci -monitor "unix:$T/monitor,server=on,wait=off" \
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

summary() {
	if [ $fail != 0 ] || [ -n "${KEEP_LOG:-}" ]; then
		echo "--- console"; tail -n 60 "$T/console.log"; cat "$T/qemu.log" "$T/spray.log" "$T/dnsmasq.log" | tail -n 20
	fi
	exit $fail
}
