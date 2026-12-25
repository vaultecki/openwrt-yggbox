#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# LuCI-Seite „yggbox“: Statusdienst, Rechte, Umschalter. Die Oberfläche selbst wird
# hier nicht bedient. Mit BROWSER=<datei> lauscht dort danach ein Unix-Socket, der zum
# Webserver der Box führt, bis man abbricht.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
is() { local d="$1" want="$2" got; got="$("${@:3}" 2>&1)"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (erhalten: $got)"; fi; }

# WLAN gibt es im Namespace nicht: Ausgaben von iw nachstellen, mit den echten MACs
in_box a mv /tmp/wireless.fertig /etc/config/wireless
mac="$(ip -n b -j link show mesh5g | python3 -c 'import json,sys;print(json.load(sys.stdin)[0]["address"])')"
cat >"$T/a/usr/sbin/iw" <<S
#!/bin/sh
case "\$*" in
"dev mesh5g info") printf 'Interface mesh5g\n\twiphy 1\n\tchannel 100 (5500 MHz), width: 80 MHz\n';;
"dev mesh2g info") printf 'Interface mesh2g\n\twiphy 0\n\tchannel 6 (2437 MHz), width: 20 MHz\n';;
"dev mesh5g station dump") printf 'Station $mac (on mesh5g)\n\tsignal:  \t-61 [-64, -63] dBm\n';;
"phy#1 channels") printf '\t* 5500 MHz [100] \n\t  DFS state: available (for 9 sec)\n\t* 5560 MHz [112] \n\t  DFS state: %s (for 9 sec)\n' "\$(cat /tmp/dfs)";;
esac
S
chmod +x "$T/a/usr/sbin/iw"; echo available >"$T/a/tmp/dfs"
# Ohne procd hier von Hand starten
in_box a yggbox-gate 1 >/dev/null 2>&1 &
sleep 3
rpc() { # sitzung objekt methode [argumente]
	ip netns exec ca curl -gsm 10 "http://[$ADM]/ubus" \
		-d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"call\",\"params\":[\"$1\",\"$2\",\"$3\",${4:-{\}}]}"
}
NONE=00000000000000000000000000000000
# Das Passwort ist wie ab Werk leer
SID="$(rpc $NONE session login '{"username":"root","password":""}' | grep -oE '"ubus_rpc_session": ?"[0-9a-f]+' | grep -oE '[0-9a-f]{32}')"
check "Anmeldung" [ -n "$SID" ]
is "Status ohne Anmeldung verweigert" 'Access denied|"result":\[6\]' rpc $NONE yggbox status
get() { rpc "$SID" yggbox status | python3 -c 'import json,sys
s=json.load(sys.stdin)["result"][1]; print(eval(sys.argv[1]))' "$1"; }
is "eigene Adresse" "^$(in_box a yggdrasilctl -json -endpoint=unix:///tmp/yggdrasil/ygg.sock getself | grep -oP '"address": "\K[^"]+')$" get 's["address"]'
is "Nachbar mit Signal und beiden Bändern" "^$BOXB -61 0 1$" get '"%s %s %s %s" % (s["boxes"][0]["address"], s["boxes"][0]["links"]["5g"]["signal"], s["boxes"][0]["links"]["5g"]["priority"], s["boxes"][0]["links"]["2g"]["priority"])'
is "Kanal und Abweichung davon" '^100 100 80 1 6$' get '"%s %s %s %s %s" % tuple(s["radios"][b][k] for b,k in [("5g","channel"),("5g","active"),("5g","width"),("2g","channel"),("2g","active")])'
is "kein Radar" False get 's["radios"]["5g"]["radar"]'
echo unavailable >"$T/a/tmp/dfs"
is "Radartreffer im Block wird erkannt" True get 's["radios"]["5g"]["radar"]'
is "Tor-Dienst meldet sich" True get 's["tor"]["wan"]'
is "Meshname passt zum Resolver" "$(grep -oE '[a-z2-7]{26}.meshname' "$T/a.log" | head -n1)" get 's["meshname"]'

# Öffentliche Peers umschalten. netifd muss Yggdrasil dafür von selbst neu starten.
in_box a sh -c "uci set network.ygg_peer0=yggdrasil_ygg_peer; uci set network.ygg_peer0.address=tcp://198.51.100.1:7; uci set network.ygg_peer0.public=1; uci commit network"
in_box a ifup ygg
peers() { [ "$(get 'len(s["peers"])')" = "$1" ]; }
check "öffentlicher Peer eingetragen" wait_for 15 peers 1
rpc "$SID" uci set '{"config":"network","section":"ygg","values":{"public_peers":"0"}}' >/dev/null
rpc "$SID" uci apply '{"rollback":false,"timeout":30}' >/dev/null
in_box a ubus call network reload
check "Abschalten entfernt ihn" wait_for 15 peers 0
check "Mesh kommt danach wieder" wait_for 20 two_links
check "abgemeldet als Abschalter sichtbar" [ "$(get 's["public_peers"]')" = False ]
is "Version" "$(grep -oP '^version = "\K[^"]+' yggbox.toml | head -n1)" get 's["yggbox"]'
is "Updatesuche ohne Anmeldung verweigert" 'Access denied|"result":\[6\]' rpc $NONE yggbox update_check
is "Updatesuche wird angestoßen" '"result":true' rpc "$SID" yggbox update_check
sleep 1
is "und meldet ihr Ergebnis" 'keine Update-Quelle' get 's["update"]["message"]'
for f in status settings; do
	is "Seite $f wird ausgeliefert" 'view.extend' ip netns exec ca curl -gs "http://[$ADM]/luci-static/resources/view/yggbox/$f.js"
done
# Zweiter Lauf der Ersteinrichtung wie nach einem Update
in_box a sh -c 'uci set system.@system[0].hostname=meine; uci set yggbox.main.share_tor=0; uci commit; cd /etc/uci-defaults; (. ./90-yggbox)'
is "Einstellungen überstehen ein Update" '^meine 0 0$' in_box a sh -c 'echo $(uci get system.@system[0].hostname) $(uci get yggbox.main.share_tor) $(uci get network.ygg.public_peers)'
if [ -n "${BROWSER:-}" ]; then
	echo available >"$T/a/tmp/dfs"
	# LuCI braucht das ubus-Objekt „system“, das sonst procd liefert
	cat >"$T/a/tmp/system.uc" <<'S'
import * as ubus from 'ubus'; import * as uloop from 'uloop';
uloop.init();
let c = ubus.connect();
let o = c.publish('system', {
	board: { call: () => ({ hostname: 'yggbox-test', model: 'Test', board_name: 'test', kernel: '6', system: 'x86',
		release: { distribution: 'OpenWrt', version: '25.12.7', revision: '', target: 'x86/64', description: 'OpenWrt 25.12.7' } }) },
	info: { call: () => ({ uptime: 100, localtime: time(), load: [ 0, 0, 0 ], memory: {} }) }
});
uloop.run();
S
	in_box a ucode /tmp/system.uc &
	in_box a sh -c '. /etc/uci-defaults/luci-i18n-base-de'
	echo '{ "state": "available", "message": "Version 9.9.9 ist verfügbar", "available": "9.9.9", "time": 1798227471 }' >"$T/a/tmp/yggbox/update.json"
	echo "Browser-Zugang: $BROWSER"
	ip netns exec ca python3 "$(dirname "$(readlink -f "$0")")/helper.py" web "$BROWSER" "$ADM" 80
fi
summary
