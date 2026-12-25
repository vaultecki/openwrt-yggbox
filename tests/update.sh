#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Was übersteht ein Update? Box a sichert mit dem echten sysupgrade, ein frisches
# Image spielt die Sicherung so ein wie beim ersten Start (lib/preinit/80_mount_root)
# und durchläuft die Ersteinrichtung. Danach sucht und lädt Box a Updates von einem Server
# im Ygg-Netz. Das Flashen selbst wird nicht geprüft, sysupgrade ist dabei ein Platzhalter.
. "$(dirname "$(readlink -f "$0")")/lib.sh"

first_boot() { chroot "$T/$1" /bin/sh -c 'export PATH=/usr/sbin:/usr/bin:/sbin:/bin
	mkdir -p /var/lock /tmp/.uci; board_detect; config_generate; cd /etc/uci-defaults; (. ./90-yggbox); uci commit' >/dev/null 2>&1; }
key() { chroot "$T/$1" /sbin/uci get network.ygg.private_key; }
address() { chroot "$T/$1" /bin/sh -c 'printf "{\"PrivateKey\":\"%s\"}" "$(uci get network.ygg.private_key)" | /usr/sbin/yggdrasil -useconf -address'; }

in_box a sh -s <<'S'
mkdir -p /etc/tor/torrc.d
echo Guard-Test >/etc/yggbox/tor-state
echo "MESH_ID='mein-mesh'" >/etc/yggbox/local.conf
echo '# eigenes' >/etc/tor/torrc.d/eigenes.conf
echo '5 5 * * * /bin/eigenes' >>/etc/crontabs/root
echo '# alte Fassung' >>/etc/yggbox/torrc
uci set firewall.ygb_lan_dns.dest_port=1       # steht für eine alte, fehlerhafte Regel
uci set firewall.ygb_abgeschafft=rule
uci set firewall.eigene=rule
uci set firewall.eigene.name=Eigene
uci commit firewall
S
in_box a sysupgrade -b /tmp/sicherung.tgz >"$T/sicherung.log" 2>&1
check "sysupgrade legt eine Sicherung an" [ -s "$T/a/tmp/sicherung.tgz" ]
unpack neu; tar -xzf "$T/a/tmp/sicherung.tgz" -C "$T/neu"; first_boot neu
unpack leer; first_boot leer

live="$(in_box a ip -6 addr show dev ygg | grep -oP 'inet6 \K2[0-9a-f]{2}:[0-9a-f:]+')"
echo "        vorher $live, danach $(address neu), ohne Sicherung $(address leer)"
check "Update behält den Schlüssel" [ -n "$(key a)" -a "$(key a)" = "$(key neu)" ]
check "Update behält die Ygg-Adresse" [ "$live" = "$(address neu)" ]
check "Gegenprobe: ohne Sicherung entsteht ein neuer Schlüssel" [ -n "$(key leer)" -a "$(key a)" != "$(key leer)" ]
check "Tors Einstiegsknoten bleiben" grep -q Guard-Test "$T/neu/etc/yggbox/tor-state"
cfg() { chroot "$T/neu" /sbin/uci -q get "$1"; }
check "neue Firewall-Regel ersetzt die alte" [ "$(cfg firewall.ygb_lan_dns.dest_port)" = 53 ]
deny "abgeschaffte Regel verschwindet" cfg firewall.ygb_abgeschafft
check "eigene Firewall-Regel bleibt" [ "$(cfg firewall.eigene.name)" = Eigene ]
check "Zonen gibt es genau einmal" [ "$(chroot "$T/neu" /sbin/uci show firewall | grep -c '=zone$')" = 4 ]
deny "torrc kommt aus dem neuen Image" grep -q 'alte Fassung' "$T/neu/etc/yggbox/torrc"
check "eigene Tor-Einstellungen bleiben" [ -f "$T/neu/etc/tor/torrc.d/eigenes.conf" ]
check "Zeitplan: eigenes bleibt, yggbox einmal" [ "$(grep -c eigenes "$T/neu/etc/crontabs/root") $(grep -c yggbox-update "$T/neu/etc/crontabs/root")" = "1 1" ]
check "Werte aus local.toml überstehen ein allgemeines Image" [ "$(chroot "$T/neu" /bin/sh -c '. /etc/yggbox/build.conf; echo $MESH_ID')" = mein-mesh ]

# --- Updates suchen und laden ---
W="$T/web"; mkdir "$W"
(cd "$W" && exec ip netns exec cb python3 -m http.server --bind :: 8000) >/dev/null 2>&1 &
export YGGBOX_KEY="$T/richtig.key"; pub="$(python3 release.py key | sed -n 's/^keys = \["\(.*\)"\]/\1/p')"
YGGBOX_KEY="$T/falsch.key" python3 release.py key >/dev/null
printf "UPDATE_URL='http://[%s]:8000'\nUPDATE_KEYS='RWQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA %s'\n" "$B" "$pub" >"$T/a/etc/yggbox/local.conf"
printf '#!/bin/sh\necho "$@" >>/tmp/sysupgrade.log\n' >"$T/a/sbin/sysupgrade"
release() { head -c 3000000 /dev/urandom >"$W/image.bin"; python3 release.py sign "$W" "$1" "${2:-test-x86}=image.bin"; }
up() { in_box a yggbox-update "$1" 2>/dev/null; python3 -c 'import json,sys;s=json.load(open(sys.argv[1]));print(s["state"],s["available"],s["message"])' "$T/a/tmp/yggbox/update.json"; }
is() { local d="$1" want="$2" got; got="$("${@:3}" 2>&1)"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (erhalten: $got)"; fi; }
flashed() { [ -s "$T/a/tmp/sysupgrade.log" ]; }
sleep 1
release 9.10.1
is "neue Version wird gefunden" '^available 9.10.1' up check
YGGBOX_KEY="$T/falsch.key" release 9.10.2
is "fremde Signatur wird abgelehnt" '^error .*Signatur' up install
release 9.10.1; sed -i 's/9.10.1/9.10.3/' "$W/release.json"
is "veränderte Liste wird abgelehnt" '^error .*Signatur' up install
release 9.10.1; printf x | dd of="$W/image.bin" bs=1 seek=100 conv=notrunc 2>/dev/null
is "verändertes Image wird abgelehnt" '^error .*Prüfsumme' up install
release 9.10.1; head -c 100000 /dev/zero >>"$W/image.bin"
is "zu großes Image wird abgelehnt" '^error .*laden' up install
release 0.0.9
is "ältere Version wird nicht installiert" '^current' up install
release 9.10.1 anderes-geraet
is "Version ohne Image für dieses Gerät" '^current .*nicht für dieses Gerät' up install
deny "bis hierher wurde nichts geflasht" flashed
release 9.10.1
is "gültiges Update wird installiert" '^installing 9' up install
is "sysupgrade prüft zuerst und behält die Einstellungen" '^--test /tmp/yggbox/update/image.bin
-q /tmp/yggbox/update/image.bin$' cat "$T/a/tmp/sysupgrade.log"

# --- Nächtlicher Lauf, ohne die zufällige Wartezeit ---
printf '#!/bin/sh\n' >"$T/a/usr/sbin/sleep"; chmod +x "$T/a/usr/sbin/sleep"
night() { # automatisch, Anfang des Schlüssels (bestimmt den Tag 0 bis 3), Alter des Images in Tagen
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
deny "nachts ohne Automatik: nur suchen" night 0 00 5
is "gefunden wird es trotzdem" '"available"' cat "$T/a/tmp/yggbox/update.json"
check "Automatik, Box ist am ersten Tag dran" night 1 00 0
deny "Automatik, Box ist erst am vierten Tag dran" night 1 03 2
check "Automatik, vierter Tag erreicht" night 1 03 3
[ $fail = 0 ] || cat "$T/sicherung.log"
summary
