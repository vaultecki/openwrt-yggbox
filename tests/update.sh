#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# What survives an update? Box a makes a backup with the real sysupgrade, a fresh image
# restores it as on first boot (lib/preinit/80_mount_root) and runs the first-boot setup.
# Then box a finds and downloads updates from a server in the Ygg network. Flashing itself
# is not tested, sysupgrade is a placeholder there.
H="$(dirname "$(readlink -f "$0")")/helper.py"
. "$(dirname "$(readlink -f "$0")")/lib.sh"

first_boot() { chroot "$T/$1" /bin/sh -c 'export PATH=/usr/sbin:/usr/bin:/sbin:/bin
	mkdir -p /var/lock /tmp/.uci; board_detect; config_generate; cd /etc/uci-defaults; (. ./90-yggbox); uci commit' >/dev/null 2>&1; }
key() { chroot "$T/$1" /sbin/uci get network.ygg.private_key; }
address() { chroot "$T/$1" /bin/sh -c 'printf "{\"PrivateKey\":\"%s\"}" "$(uci get network.ygg.private_key)" | /usr/sbin/yggdrasil -useconf -address'; }

in_box a sh -s <<'S'
mkdir -p /etc/tor/torrc.d
echo Guard-Test >/etc/yggbox/tor-state
echo "MESH_ID='my-mesh'" >/etc/yggbox/local.conf
echo '# custom' >/etc/tor/torrc.d/custom.conf
echo '5 5 * * * /bin/custom' >>/etc/crontabs/root
echo '# old version' >>/etc/yggbox/torrc
uci set firewall.ygb_lan_dns.dest_port=1       # stands for an old, faulty rule
uci set firewall.ygb_retired=rule
uci set firewall.custom=rule
uci set firewall.custom.name=Custom
uci commit firewall
S
in_box a sysupgrade -b /tmp/backup.tgz >"$T/backup.log" 2>&1
check "sysupgrade creates a backup" [ -s "$T/a/tmp/backup.tgz" ]
unpack new; tar -xzf "$T/a/tmp/backup.tgz" -C "$T/new"; first_boot new
unpack blank; first_boot blank

live="$(in_box a ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+')"
echo "        before $live, after $(address new), without backup $(address blank)"
check "update keeps the key" [ -n "$(key a)" -a "$(key a)" = "$(key new)" ]
check "update keeps the Ygg address" [ "$live" = "$(address new)" ]
check "cross-check: without backup a new key is created" [ -n "$(key blank)" -a "$(key a)" != "$(key blank)" ]
check "Tor's entry guards stay" grep -q Guard-Test "$T/new/etc/yggbox/tor-state"
cfg() { chroot "$T/new" /sbin/uci -q get "$1"; }
check "new firewall rule replaces the old one" [ "$(cfg firewall.ygb_lan_dns.dest_port)" = 53 ]
deny "retired rule disappears" cfg firewall.ygb_retired
check "custom firewall rule stays" [ "$(cfg firewall.custom.name)" = Custom ]
check "zones exist exactly once" [ "$(chroot "$T/new" /sbin/uci show firewall | grep -c '=zone$')" = 4 ]
deny "torrc comes from the new image" grep -q 'old version' "$T/new/etc/yggbox/torrc"
check "custom Tor settings stay" [ -f "$T/new/etc/tor/torrc.d/custom.conf" ]
check "crontab: custom entry stays, yggbox only once" [ "$(grep -c custom "$T/new/etc/crontabs/root") $(grep -c yggbox-update "$T/new/etc/crontabs/root")" = "1 1" ]
check "values from local.toml survive a general image" [ "$(chroot "$T/new" /bin/sh -c '. /etc/yggbox/build.conf; echo $MESH_ID')" = my-mesh ]

# --- Finding and downloading updates ---
W="$T/web"; mkdir "$W"
(cd "$W" && exec ip netns exec cb python3 -m http.server --bind :: 8000) >/dev/null 2>&1 &
export YGGBOX_KEY="$T/good.key"; pub="$(python3 release.py key | sed -n 's/^keys = \["\(.*\)"\]/\1/p')"
YGGBOX_KEY="$T/wrong.key" python3 release.py key >/dev/null
printf "UPDATE_URL='http://[%s]:8000'\nUPDATE_KEYS='RWQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA %s'\n" "$B" "$pub" >"$T/a/etc/yggbox/local.conf"
printf '#!/bin/sh\necho "$@" >>/tmp/sysupgrade.log\n' >"$T/a/sbin/sysupgrade"
release() { head -c 3000000 /dev/urandom >"$W/image.bin"; python3 release.py sign "$W" "$1" "${2:-test-x86}=image.bin"; }
up() { in_box a yggbox-update "$1" 2>/dev/null; python3 -c 'import json,sys;s=json.load(open(sys.argv[1]));print(s["state"],s["available"],s["message"])' "$T/a/tmp/yggbox/update.json"; }
is() { local d="$1" want="$2" got; got="$("${@:3}" 2>&1)"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (got: $got)"; fi; }
flashed() { [ -s "$T/a/tmp/sysupgrade.log" ]; }
sleep 1
release 9.10.1
is "status file stays valid JSON with any text" '^a"b\\c$' in_box a sh -c '
	. /usr/share/libubox/jshn.sh
	eval "$(sed -n "/^status() {/,/^}/p" /usr/sbin/yggbox-update)"
	STATUS=/tmp/json-test; status current "a\"b\\c"; jsonfilter -i $STATUS -e "@.message"'
is "new version is found" '^available 9.10.1' up check
YGGBOX_KEY="$T/wrong.key" release 9.10.2
is "foreign signature is rejected" '^error .*signature' up install
release 9.10.1; sed -i 's/9.10.1/9.10.3/' "$W/release.json"
is "modified list is rejected" '^error .*signature' up install
release 9.10.1; printf x | dd of="$W/image.bin" bs=1 seek=100 conv=notrunc 2>/dev/null
is "modified image is rejected" '^error .*checksum' up install
release 9.10.1; head -c 100000 /dev/zero >>"$W/image.bin"
is "oversized image is rejected" '^error .*downloaded' up install
release 0.0.9
is "older version is not installed" '^current' up install
release 9.10.1 other-device
is "version without an image for this device" '^current .*not available for this device' up install
deny "nothing has been flashed so far" flashed
# From the Ygg network it is fetched directly. A redirect could lead it to the internet without Tor.
ip netns exec cb python3 "$H" redirect 8001 "http://[$B]:8001/elsewhere" "$T/hits" &
cp "$T/a/etc/yggbox/local.conf" "$T/local.conf"
sed -i "s/:8000/:8001/" "$T/a/etc/yggbox/local.conf"; sleep 0.5
is "a redirect within the Ygg network is not followed" '^error' up check
deny "nobody arrived at its target" [ -s "$T/hits" ]
check "cross-check: with --location it would be" ip netns exec a curl -gsfL -m 5 -o /dev/null "http://[$B]:8001/x"
check "and be noticed" [ -s "$T/hits" ]
cp "$T/local.conf" "$T/a/etc/yggbox/local.conf"
release 9.10.1
is "valid update is installed" '^installing 9' up install
is "sysupgrade tests first and keeps the settings" '^--test /tmp/yggbox/update/image.bin
-q /tmp/yggbox/update/image.bin$' cat "$T/a/tmp/sysupgrade.log"

# --- Nightly run, without the random delay ---
printf '#!/bin/sh\n' >"$T/a/usr/sbin/sleep"; chmod +x "$T/a/usr/sbin/sleep"
night() { # automatic, start of the key (determines the day 0 to 3), age of the image in days
	: >"$T/a/tmp/sysupgrade.log"
	in_box a sh -c "uci set yggbox.main.auto_update=$1; uci set network.ygg.public_key=$2; uci commit"
	python3 - "$W/release.json" "$3" <<-'P'
		import datetime, json, sys
		s = json.load(open(sys.argv[1]))
		s["date"] = str(datetime.datetime.now(datetime.timezone.utc).date() - datetime.timedelta(int(sys.argv[2])))
		json.dump(s, open(sys.argv[1], "w"))
	P
	"$USIGN" -S -m "$W/release.json" -s "$YGGBOX_KEY" -x "$W/release.json.sig"
	timeout 20 ip netns exec a chroot "$T/a" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin yggbox-update cron
	flashed
}
USIGN="$(ls build/work/*/openwrt-imagebuilder-*/staging_dir/host/bin/usign | head -n1)"
deny "at night without automatic updates: only check" night 0 00 5
is "it is found all the same" '"available"' cat "$T/a/tmp/yggbox/update.json"
check "automatic, it is the box's turn on the first day" night 1 00 0
deny "automatic, the box's turn is on the fourth day only" night 1 03 2
check "automatic, fourth day reached" night 1 03 3
[ $fail = 0 ] || cat "$T/backup.log"
summary
