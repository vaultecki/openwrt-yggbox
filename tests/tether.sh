#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# A phone at the USB port as internet connection. Boots the finished test image in QEMU, which
# plugs in a USB network device. Needs the same programs as boot.sh and no internet.
. "$(dirname "$(readlink -f "$0")")/vm.sh"
ip -n phone addr add 192.168.42.129/24 dev eth0
ip -n phone addr add 2001:db8:42::1/64 dev eth0 nodad
for n in inet phone; do # the same address in both, answers which one it is
	ip -n $n addr add 203.0.113.1/32 dev lo
	mkdir "$T/www$n"; echo "by $n" >"$T/www$n/index.html"
	ip netns exec $n python3 -m http.server --bind 203.0.113.1 --directory "$T/www$n" 8000 >/dev/null 2>&1 &
done
ip -n phone addr add 2001:db8:99::1/128 dev lo
ip netns exec phone python3 -m http.server --bind 2001:db8:99::1 --directory "$T/wwwphone" 8000 >/dev/null 2>&1 &
ip netns exec phone dnsmasq --no-daemon --user=root --conf-file=/dev/null --no-resolv --no-hosts --pid-file= \
	--dhcp-leasefile=$T/leases2 --interface=eth0 --dhcp-range=192.168.42.50,192.168.42.99 \
	--dhcp-range=2001:db8:42::,ra-stateless --enable-ra >"$T/dnsmasq2.log" 2>&1 &
ip netns exec phone tcpdump -Z root -U -ni eth0 -w "$T/usb.pcap" 2>/dev/null &
monitor() { python3 -c 'import socket,sys,time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.3); s.sendall((sys.argv[2] + "\n").encode()); time.sleep(0.5)' "$T/monitor" "$1"; }
plug() { monitor "device_add usb-net,netdev=usb,id=phone,mac=52:54:00:00:00:03"; }
unplug() { monitor "device_del phone"; }
way() { box_is "curl -sm 3 http://203.0.113.1:8000/" "by $1"; }
uplink() { box_is "ubus call yggbox status | jsonfilter -e @.uplink" "$1"; }
usb_seen() { tcpdump -nr "$T/usb.pcap" "$1" 2>/dev/null | wc -l; }

check "first boot" booted
box 'rm -f /etc/uci-defaults/91-yggbox-wlan' >/dev/null # no radio here, see boot.sh
check "internet at the WAN port" wait_for 20 way inet
check "shown on the status page" uplink wan
plug
check "phone plugged in: it is used, although the WAN still works" wait_for 30 way phone
check "shown on the status page" uplink tether
check "its device has the fixed name" box_is 'readlink /sys/class/net/tether/device/driver | grep -cE "cdc_ether|rndis_host"' 1
check "yggbox-gate knows about the internet connection" wait_for 15 box_is 'jsonfilter -i /tmp/yggbox/status -e @.wan' true
check "it is in the firewall zone of the WAN" box_is "nft list chain inet fw4 input | grep -c 'tether.*jump input_wan'" 1
check "it gets an IPv6 address as well" wait_for 40 box_is "ip -6 addr show dev tether scope global | grep -c inet6" 1
IP4="$(box "ip -4 -o addr show dev tether | sed 's/.*inet \([0-9.]*\).*/\1/'" | tail -n1)"
IP6="$(box "ip -6 -o addr show dev tether scope global | sed 's/.*inet6 \([0-9a-f:]*\).*/\1/'" | tail -n1)"
echo "        box at the phone: $IP4 $IP6"
check "the phone reaches the box" ip netns exec phone ping -c1 -W2 "$IP4"
check "it has addresses for both" [ -n "$IP4" -a -n "$IP6" ]
for p in 22 53 80 443 9040 9054 9055; do
	deny "but not port $p" C phone "http://$IP4:$p/" "http://[$IP6]:$p/"
done
deny "the client does not reach the phone" C ca "http://[2001:db8:42::1]:8000/"

unplug
check "phone unplugged: back to the WAN" wait_for 30 way inet
check "shown on the status page" uplink wan
ip -n vm link set wan nomaster
plug
check "phone again, WAN without internet" wait_for 30 way phone
check "restart with the phone plugged in" reboot_box
check "it is used at once" wait_for 30 way phone
check "IPv6 as well" wait_for 40 box_is "curl -gsm 3 'http://[2001:db8:99::1]:8000/'" "by phone"
check "client reaches the administration" wait_for 20 C ca "http://[fd79:6762:6f78::1]/"
sleep 5
n=$(usb_seen "$LEAK"); all=$(usb_seen '')
check "nothing got past Tor to the phone ($n of $all packets)" [ "$n" = 0 -a "$all" -gt 10 ]
box 'uci delete network.ygb_block; uci delete network.ygb_block6; uci commit; /etc/init.d/network reload; /etc/init.d/yggbox-guard stop; nft flush ruleset; ip rule del prio 32705; ip -6 rule del prio 32705' >/dev/null
sleep 6
n=$(usb_seen "$LEAK"); check "cross-check: without any lock packets get out ($n)" [ "$n" -gt 50 ]
summary
