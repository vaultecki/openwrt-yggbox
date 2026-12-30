#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# Boots the finished test image in QEMU, three times:
#   1. first boot   2. with a broken firewall rule   3. cross-check without any lock
# From before power-on a client keeps trying to get past Tor, and the WAN is recorded.
# SLOW=1 emulates the CPU, which makes it about as busy as a small router on a cold boot.
# Needs qemu-system-x86_64, tcpdump and dnsmasq, and /dev/kvm to be quick. Before: ./build.sh test-x86
. "$(dirname "$(readlink -f "$0")")/vm.sh"
ip netns exec inet python3 $H ntpd 2001:db8::1 3600 &

s=$SECONDS
check "first boot" booted
echo "        after $((SECONDS - s)) s"
for p in yggdrasil tor odhcpd uhttpd dropbear yggbox-dns yggbox-gate ntpd crond; do
	check "$p is running" wait_for 20 box_is "pgrep -f $p >/dev/null && echo yes" yes
done
check "WAN gets its address" wait_for 20 box_is "ip -4 addr show dev eth1 | grep -c 198.51.100." 1
# The clock of the box is an hour behind. ntpd starts before the WAN has DNS servers.
hour_ahead() { local d=$(($(box 'date +%s' | tail -n1) - $(date +%s))); [ $d -gt 3500 ] && [ $d -lt 3700 ]; }
check "box finds a time server and sets its clock" wait_for 40 hour_ahead
check "and passes the time on" wait_for 90 sh -c "ip netns exec ca python3 $H ntp fd79:6762:6f78::1 | grep -qE 'stratum [1-9] offset 3(599|600|601)\$'"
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

summary
