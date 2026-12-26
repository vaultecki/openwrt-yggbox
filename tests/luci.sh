#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
#
# yggbox page in LuCI: status service, permissions, switches, translation. The user
# interface itself is not operated here. With BROWSER=<file>, a Unix socket that leads to
# the web server of the box listens there afterwards, until you abort.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
is() { local d="$1" want="$2" got; got="$("${@:3}" 2>&1)"; if [[ $got =~ $want ]]; then ok "$d"; else bad "$d (got: $got)"; fi; }

# There is no Wi-Fi in the namespace: imitate the output of iw, with the real MACs
in_box a mv /tmp/wireless.done /etc/config/wireless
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
# No procd here, so start by hand
in_box a yggbox-gate 1 >/dev/null 2>&1 &
sleep 3
# LuCI needs the ubus object "system", which procd normally provides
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
rpc() { # session object method [arguments]
	ip netns exec ca curl -gsm 10 "http://[$ADM]/ubus" \
		-d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"call\",\"params\":[\"$1\",\"$2\",\"$3\",${4:-{\}}]}"
}
NONE=00000000000000000000000000000000
login() { rpc $NONE session login "{\"username\":\"root\",\"password\":\"$1\"}" | grep -oE '"ubus_rpc_session": ?"[0-9a-f]+' | grep -oE '[0-9a-f]{32}'; }
refused='Access denied|"result":\[6\]'
# The password is empty, as it is by default: only setting one is possible
SID="$(login '')"
check "login without a password" [ -n "$SID" ]
is "then no status" "$refused" rpc "$SID" yggbox status
is "no settings" "$refused" rpc "$SID" uci set '{"config":"system","section":"ntp","values":{"enabled":"0"}}'
is "no other LuCI functions" "$refused" rpc "$SID" luci setPassword '{"username":"root","password":"x"}'
page() { # password; what LuCI shows after logging in with the form
	rm -f "$T/jar"
	ip netns exec ca curl -gsLm 15 -c "$T/jar" -b "$T/jar" --data-urlencode luci_username=root --data-urlencode "luci_password=$1" \
		"http://[$ADM]/cgi-bin/luci/"
}
is "LuCI opens the page for setting one" 'yggbox/setup' page ''
is "too short a password is refused" '"result":false' rpc "$SID" yggbox setup '{"password":"short"}'
is "password is set" '"result":true' rpc "$SID" yggbox setup '{"password":"it'"'"'s $(secret)"}'
check "empty password no longer works" [ -z "$(login '')" ]
is "it cannot be replaced this way" '"result":true' rpc "$SID" yggbox setup '{"password":"another one"}'
SID="$(login 'it'"'"'s $(secret)')"
check "login with the new password, special characters included" [ -n "$SID" ]
is "LuCI now opens the status page" 'yggbox/status' page 'it'"'"'s $(secret)'
is "status refused without login" 'Access denied|"result":\[6\]' rpc $NONE yggbox status
get() { rpc "$SID" yggbox status | python3 -c 'import json,sys
s=json.load(sys.stdin)["result"][1]; print(eval(sys.argv[1]))' "$1"; }
is "own address" "^$(in_box a yggdrasilctl -json -endpoint=unix:///tmp/yggdrasil/ygg.sock getself | grep -oP '"address": "\K[^"]+')$" get 's["address"]'
is "neighbour with signal and both bands" "^$BOXB -61 1 2$" get '"%s %s %s %s" % (s["boxes"][0]["address"], s["boxes"][0]["links"]["5g"]["signal"], s["boxes"][0]["links"]["5g"]["priority"], s["boxes"][0]["links"]["2g"]["priority"])'
is "channel and deviation from it" '^100 100 80 1 6$' get '"%s %s %s %s %s" % tuple(s["radios"][b][k] for b,k in [("5g","channel"),("5g","active"),("5g","width"),("2g","channel"),("2g","active")])'
is "no radar" False get 's["radios"]["5g"]["radar"]'
echo unavailable >"$T/a/tmp/dfs"
is "radar hit in the channel block is detected" True get 's["radios"]["5g"]["radar"]'
is "Tor service reports" True get 's["tor"]["wan"]'
is "mesh name matches the resolver" "$(grep -oE '[a-z2-7]{26}.meshname' "$T/a.log" | head -n1)" get 's["meshname"]'

# Switch public peers. netifd has to restart Yggdrasil for that by itself.
in_box a sh -c "uci set network.ygg_peer0=yggdrasil_ygg_peer; uci set network.ygg_peer0.address=tcp://198.51.100.1:7; uci set network.ygg_peer0.public=1; uci commit network"
in_box a ifup ygg
peers() { [ "$(get 'len(s["peers"])')" = "$1" ]; }
check "public peer configured" wait_for 15 peers 1
rpc "$SID" uci set '{"config":"network","section":"ygg","values":{"public_peers":"0"}}' >/dev/null
rpc "$SID" uci apply '{"rollback":false,"timeout":30}' >/dev/null
in_box a ubus call network reload
check "switching off removes it" wait_for 15 peers 0
check "mesh comes back afterwards" wait_for 20 two_links
check "visible as switched off" [ "$(get 's["public_peers"]')" = False ]
is "version" "$(grep -oP '^version = "\K[^"]+' yggbox.toml | head -n1)" get 's["yggbox"]'
is "update check refused without login" 'Access denied|"result":\[6\]' rpc $NONE yggbox update_check
is "update check is started" '"result":true' rpc "$SID" yggbox update_check
sleep 1
is "and reports its result" 'Update source not reachable|no update source' get 's["update"]["message"]'
for f in status settings; do
	is "page $f is served" 'view.extend' ip netns exec ca curl -gs "http://[$ADM]/luci-static/resources/view/yggbox/$f.js"
done
is "browser gets the German texts" 'Kein Nachbar über Funk oder Kabel' ip netns exec ca curl -gsLm 10 "http://[$ADM]/cgi-bin/luci/admin/translations/de"
# LuCI silently shows the English text if a translation is missing
texts() { python3 - <<'P'
import json, pathlib, re, render
files = pathlib.Path("files")
used = {json.loads(f'"{t}"') for js in (files / "www").rglob("*.js") for t in re.findall(r"\b_\('([^']*)'\)", js.read_text())}
used |= {e["title"] for e in json.load(open(files / "usr/share/luci/menu.d/yggbox.json")).values()} - {"yggbox"}
used |= {e["description"] for e in json.load(open(files / "usr/share/rpcd/acl.d/yggbox.json")).values()}
used |= set(re.findall(r'(?:status [a-z]+|fail) "([^"$]+)"', (files / "usr/sbin/yggbox-update").read_text()))
for lang, known in render.translations().items():
    form = lambda t: re.findall(r"%.", t)
    print(lang, "missing", sorted(used - set(known)), "unused", sorted(set(known) - used),
          "placeholders", [t for t in known if form(t) != form(known[t])])
P
}
is "every text is translated" '^de missing \[\] unused \[\] placeholders \[\]$' texts
# Second run of the first-boot setup, as after an update
in_box a sh -c 'uci set system.@system[0].hostname=mybox; uci set yggbox.main.share_tor=0; uci commit; cd /etc/uci-defaults; (. ./90-yggbox)'
is "settings survive an update" '^mybox 0 0$' in_box a sh -c 'echo $(uci get system.@system[0].hostname) $(uci get yggbox.main.share_tor) $(uci get network.ygg.public_peers)'
is "an update does not lock LuCI again" 'yggbox/status' page 'it'"'"'s $(secret)'
if [ -n "${BROWSER:-}" ]; then
	echo available >"$T/a/tmp/dfs"
	in_box a sh -c '. /etc/uci-defaults/luci-i18n-base-de'
	# Show the first login, with an empty password
	in_box a sh -c "sed -i 's/^root:[^:]*/root:/' /etc/shadow; yggbox-login"
	echo '{ "state": "available", "message": "Version %s is available", "version": "9.9.9", "available": "9.9.9", "time": 1798227471 }' >"$T/a/tmp/yggbox/update.json"
	echo "Browser access: $BROWSER"
	ip netns exec ca python3 "$(dirname "$(readlink -f "$0")")/helper.py" web "$BROWSER" "$ADM" 80
fi
summary
