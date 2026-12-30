# Testing

> **Hardware tests have only just begun.** All suites run in virtual boxes. Passing them does not show that an image works on a
> router, see [what the tests do not cover](#what-the-tests-do-not-cover).

The tests run virtual boxes: the real OpenWrt root file system of the image in Linux network namespaces, connected by
virtual cables instead of radio. They need no root, but unprivileged user namespaces must be allowed.

```
./build.sh test-x86        # first, and again after changing packages or settings
tests/run.sh
```

Programs, pages and service files (`files/usr/sbin`, `files/usr/share`, `files/www`, `files/etc/init.d`,
`files/etc/yggbox`, `files/lib/netifd/proto`) are taken from the working directory, so changes there need no rebuild. Everything else comes from
the image. The exceptions are `tests/boot.sh` and `tests/tether.sh`, see below.

| Suite | Checks | Internet |
|---|---|---|
| `tests/run.sh` | peering over both meshes, reachability between clients, all blocked paths including from the WAN, no leaks while the firewall restarts or does not load, rate limits, a client posing as the router, failure of the 5 GHz mesh | no |
| `tests/switch.sh` | two boxes and a server with Yggdrasil on one switch, without internet, DHCP or mesh: they find each other and clients reach the server; cable preferred, mesh takes over when it is unplugged; a server in the LAN and a laptop in the Wi-Fi with their own Yggdrasil, the laptop moves to the other box | no |
| `tests/roam.sh` | an ordinary client moves between two boxes without noticing: internet and DNS continue at once, also with its old address | no |
| `tests/nested.sh` | the WAN port of a box in the LAN of another: they find each other, DNS keeps working, an ordinary router is still accepted | no |
| `tests/boot.sh` | the image boots in QEMU with all its start scripts, while a client keeps trying to get past Tor and the WAN is recorded from power-on; an hour too slow, the clock is set from a time server; key survives a reboot; broken firewall rules | no |
| `tests/tether.sh` | the image in QEMU with a USB network device in place of a phone: plugging in, unplugging, restart, preferred over the WAN, nothing gets past Tor, the phone does not reach the box | no |
| `tests/tor.sh` | resolver, `.meshname`, `.onion`, browsing through Tor, no leaks at the WAN port | yes |
| `tests/hostile.sh` | a neighbour that invents gateways, a gateway that fails repeatedly, clients that flood the resolver, a Tor that hangs | no |
| `tests/slow.sh` | Yggdrasil's device appears late or the first start hangs: the interface comes up all the same; retry pause for peers | no |
| `tests/gate.sh` | four boxes in a chain, only the outer two with internet: finding gateways, the proxy's limits, time, a broken proxy, a box that disappears | yes |
| `tests/gate.sh uplink` | the same, but at the end a box loses its internet connection instead | yes |
| `tests/gate.sh clock` | the outer box hands out a wrong time; wrong clocks are detected and corrected. Needs `gcc` | yes |
| `tests/luci.sh` | setting the first password, status service, permissions, switching public peers, settings surviving an update, complete translation | no |
| `tests/update.sh` | key and address survive an update, new rules replace old ones, wrong signatures, images and versions are rejected, redirects are not followed within Yggdrasil, the nightly run | no |

`tests/boot.sh` and `tests/tether.sh` need `qemu-system-x86_64`, `tcpdump` and `dnsmasq`, and access to `/dev/kvm` to be
quick (under two minutes). They use the finished image, so every change needs `./build.sh test-x86` first.
`SLOW=1 tests/boot.sh` emulates the CPU and takes several minutes.

Each line of the output starts with `ok` or `FAIL`, and the exit code is 0 if everything passed. Many
blocked paths have a counter-check: with the firewall off, the same connection must work, otherwise the test would
prove nothing.

The suites can run in parallel. The ones that use the live Tor network can occasionally fail because a connection
through Tor hangs. Run them again before looking for a bug.

`tests/lib.sh` and `tests/vm.sh` set up the boxes, `tests/helper.py` contains the small servers and clients the tests talk to.

## Looking at the LuCI page

`BROWSER=<file> tests/luci.sh` keeps the box running after the test and opens a Unix socket at `<file>` that leads to its
web server. For example, with `socat`:

```
BROWSER=/tmp/yggbox.sock tests/luci.sh
socat TCP-LISTEN:8080,bind=127.0.0.1,fork UNIX-CONNECT:/tmp/yggbox.sock   # in a second terminal
```

Then open `http://127.0.0.1:8080/cgi-bin/luci/`. User `root`, empty password.

## What the tests do not cover

- radio: Wi-Fi, mesh, range, radar detection. `tests/luci.sh` uses made-up radio data.
- booting on a router and flashing. `tests/boot.sh` boots a PC image without Wi-Fi.
- setting the clock from other boxes, which is not allowed in a namespace. `tests/boot.sh` covers it with an own internet connection
- PPPoE, transmit power and power consumption
- the pages themselves: `tests/luci.sh` checks their data, but does not operate them

This needs real hardware, see the [roadmap](roadmap.md).
