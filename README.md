<img src="logo.svg" alt="" width="140" align="right">

# yggbox

An image generator for OpenWrt routers that form a community network without any central servers. In spirit it
is like [Freifunk](https://freifunk.net/en/), but there is no controller, no registration and no VPN gateway.

Flash a box, put it up, and it joins: boxes find each other over a wireless mesh (802.11s) and connect through
[Yggdrasil](https://yggdrasil-network.github.io/). Everything else on the internet is reached through
[Tor](https://www.torproject.org/), never directly.

- **Clients are full participants.** Every device gets a public Yggdrasil address, is reachable and can offer
  services.
- **Nothing central.** If the internet goes down, the local network keeps working.
- **The operator's IP address stays out of it.** Guests never reach the internet through it directly.
- **Boxes without internet access** find a neighbour that shares its Tor access and its clock, or use a phone
  [by USB](doc/administration.md#a-phone-as-internet-connection).

```
client ──Wi-Fi/LAN──> yggbox ──┬─ 200::/7 ────────> Yggdrasil ──┬─ 802.11s ──> other boxes
                               │                                └─ WAN ──────> same switch, public peers
                               ├─ other TCP, DNS ─> Tor ──────── WAN or another box
                               └─ anything else ──> rejected
```

> [!WARNING]
> **Hardware tests have only just begun.** On 30 December 2026, yggbox ran on a real router for the first time: 0.0.4
> on a GL.iNet GL-MT3000. Client Wi-Fi, name resolution and internet through Tor work there. Mesh, radar detection,
> USB tethering, updates on a device and long-term use are still unproven and tested in virtual boxes at most. The
> [0.0.x releases](https://github.com/vaultecki/openwrt-yggbox/releases) are prereleases for testing.
>
> If you try it anyway, use a device you can recover through its bootloader, and do not mount it out of reach. What is
> missing: [roadmap](doc/roadmap.md).

## Quick start

Download a [test image](https://github.com/vaultecki/openwrt-yggbox/releases) for the GL-MT3000, the GL-MT6000 or the Cudy
AP3000 Outdoor, or build your own:

```
cp local.toml.example local.toml   # optional: SSH keys, your own Wi-Fi name
./build.sh glinet_gl-mt3000        # one device; without an argument: all of them
```

Your own images end up in `build/images/<device>/`. After flashing, connect a computer by cable and open
`http://[fd79:6762:6f78::1]/`. The password is empty, so set one first. Boxes with a single network port are
[reached differently](doc/administration.md#access).

Routers that should work are listed in [hardware](doc/hardware.md). The reference devices are the GL.iNet GL-MT3000
and GL-MT6000. So far, only the GL-MT3000 has been tried, and only briefly.

## Before you put one up

- Anyone may join, including people with bad intentions. Devices behind a box are reachable from the whole
  Yggdrasil network and need their own firewall.
- The Wi-Fi is open. Anyone nearby can read what applications do not encrypt themselves.
- Tor hides the IP address but does not make anyone anonymous. Tor Browser and OnionShare, which bring their own Tor,
  [do not connect behind a box](doc/name-resolution.md#programs-with-their-own-tor) without extra settings.

The [trust model](doc/trust-model.md) explains who can do what, and lists the known limits.

## Documentation

| Topic | Contents |
|---|---|
| [Architecture](doc/architecture.md) | how the parts fit together, addresses, firewall rules, packages |
| [Radio](doc/radio.md) | mesh on two bands, channels, radar detection |
| [Name resolution](doc/name-resolution.md) | `.meshname`, `.onion`, Tor as IPv6-to-IPv4 translator |
| [Tor and time without internet access](doc/tor-and-time.md) | how boxes find and share access |
| [Applications](doc/applications.md) | what to use the network for, preparing for an outage |
| [Trust model](doc/trust-model.md) | threats, logging, limits |
| [Administration](doc/administration.md) | access, the LuCI page |
| [Updates](doc/updates.md) | signed releases, what survives an update |
| [Building](doc/building.md) | settings, repository layout, adding a device |
| [Testing](doc/testing.md) | the test suites and what they do not cover |
| [Hardware](doc/hardware.md) | compatible devices, known OpenWrt bugs |
| [Roadmap](doc/roadmap.md) | milestones and open questions |

## Thanks

- [Plasmoid77](https://github.com/Plasmoid77/Yggdrasil-OpenWRT) found and described why Yggdrasil sometimes does not come
  up on OpenWrt after a cold boot, and why it can take over an hour to reach its peers again after an outage. Both are
  fixed here since 0.0.2.

## License

GPL-2.0-or-later, see [LICENSE](LICENSE). Exception: `files/lib/netifd/proto/yggdrasil.sh` is a modified copy from
[openwrt/packages](https://github.com/openwrt/packages) and is licensed under GPL-2.0-only.

The images also contain, as separate programs:

- [Yggdrasil](https://github.com/yggdrasil-network/yggdrasil-go), [LGPL-3.0 with a linking exception](https://github.com/yggdrasil-network/yggdrasil-go/blob/v0.5.12/LICENSE)
- [Tor](https://gitlab.torproject.org/tpo/core/tor), [BSD-3-Clause](https://gitlab.torproject.org/tpo/core/tor/-/blob/tor-0.4.9.18/LICENSE)
- [OpenWrt](https://github.com/openwrt/openwrt) with the Linux kernel, mostly GPL-2.0

Finished images contain many other packages with licenses of their own. If you distribute images, you must meet
those terms too. For GPL packages, that means making the corresponding source code available. The notes of each
[release](https://github.com/vaultecki/openwrt-yggbox/releases) link to it.
