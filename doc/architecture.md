# Architecture

```
client ──Wi-Fi/LAN──> yggbox ──┬─ 200::/7 ────────> Yggdrasil ──┬─ 802.11s ──> other boxes
                               │                                └─ WAN ──────> same switch, public peers
                               ├─ other TCP, DNS ─> Tor ──────── WAN or another box
                               └─ anything else ──> rejected
```

- **The mesh is only transport.** 802.11s carries nothing but Yggdrasil connections. LAN and mesh are not bridged,
  each box has its own network. Neighbours find each other through Yggdrasil multicast.
- **Addresses.** Each box derives its own `/64` within `300::/8` from its key and announces it by router
  advertisement.
- **No IPv4 for clients.** Wired LAN and Wi-Fi are IPv6 only. IPv4 exists only on the WAN port. Tor reaches
  IPv4-only destinations for the client, see [name resolution](name-resolution.md).
- **Moving around.** All boxes use the same Wi-Fi name, so a device moves from one to the next without noticing. It gets
  a new address, but keeps the old one for a while. Three things make this work without an interruption:
  - The LAN side of every box has the same MAC address and link-local address, so the device keeps its router.
  - If a device still uses its address from the previous box, the replies go back into the LAN and not to that box.
    This applies to everything the box answers itself: Tor, DNS and time.
  - Addresses expire after four to six minutes without renewal. Until then, the device cannot reach clients of the
    previous box, because it still takes them for local.

  Connections that were open while moving break. A device that runs Yggdrasil itself keeps its own address: it finds the
  box by multicast, no configured peer is needed. Devices at the new box reach it there within seconds. For others it
  can take a few minutes, until its Yggdrasil notices that the old connection is dead. Restarting Yggdrasil on the
  device helps.
- **Devices with their own Yggdrasil.** They can be connected to the LAN, the Wi-Fi or the switch at the WAN port, and
  others should use the address of their Yggdrasil. The one from the box's network then only works within the same
  LAN, because replies to other boxes leave through the device's own Yggdrasil.
- **Open client Wi-Fi.** No password and the same network name everywhere. Anyone nearby can read traffic that
  applications do not encrypt themselves.
- **Open mesh.** A shared mesh password makes no sense in a network anyone may join. Yggdrasil encrypts end to end,
  and the mesh only allows Yggdrasil peering.
- **Transparent Tor.** TCP is redirected to Tor's `TransPort`. DNS goes to the box's own resolver, which asks Tor.
- **Same switch.** Boxes whose WAN ports are connected to the same network, for example the switch of a building, also
  find each other there, and so does a server that runs Yggdrasil with multicast enabled, which is its default. This
  needs neither internet nor DHCP, only a switch that lets its ports talk to each other. The cable is preferred over
  radio. It does not work past a router, or if the WAN port uses PPPoE. The WAN port of a box may also be connected to the
  LAN of another one. It then does not use that box as a router, but finds it as a neighbour and shares its Tor access.
  Do not connect boxes LAN to LAN: they all use the same MAC and administration address there and do not find each
  other.
- **Public Yggdrasil peers.** Boxes with a WAN connection use a few by default, so that distant islands find each
  other. This can be switched off. After an outage, they are tried again every minute at most.
- **Slow start.** Our copy of [yggdrasil.sh](../files/lib/netifd/proto/yggdrasil.sh) waits until Yggdrasil has created
  its network device before it reports the interface as ready. The original does not, and on a busy cold boot the
  interface can then stay pending forever. In case a package update replaces our copy, yggbox-gate restarts an interface
  that is pending for more than a minute. This problem and the long pauses between attempts to reach a peer were found
  and described by [Plasmoid77](https://github.com/Plasmoid77/Yggdrasil-OpenWRT).

## Firewall rules

"WAN" also means a [phone at the USB port](administration.md#a-phone-as-internet-connection).

Principle: if Tor or Yggdrasil fails, there is no connection rather than a direct one.

| From | To | Rule |
|---|---|---|
| LAN | WAN | no forwarding, neither IPv4 nor IPv6 |
| LAN | `200::/7` | directly through Yggdrasil, never through Tor; also for Yggdrasil addresses from public DNS |
| LAN, TCP | other destinations | redirected to Tor |
| LAN, DNS (port 53) | anywhere except `200::/7` | redirected to the box's resolver |
| LAN, NTP (port 123) | anywhere except `200::/7` | redirected to the box's time server |
| LAN, DNS over TLS (port 853) | anywhere except `200::/7` | rejected |
| LAN, other UDP/ICMP | outside | rejected, so that clients quickly fall back to TCP |
| Yggdrasil | LAN | open, clients are reachable |
| Yggdrasil | box | closed except ICMPv6, DNS for the box's own names, NTP and [Tor access](tor-and-time.md) (UDP 9054, TCP 9055). These services have [rate limits](../files/etc/yggbox/limit.nft) per node and in total; no administration |
| Yggdrasil, LAN | WAN through the box | closed |
| Mesh | box | only what Yggdrasil needs for peering |
| WAN | box | Yggdrasil peering from link-local addresses, that is from the same network segment only; DHCP, the ICMPv6 that IPv6 needs, IPv4 ping. On devices with a single port also administration over IPv4 |
| LAN | box | IPv6 only: Yggdrasil peering, DNS, NTP, DHCPv6 (information only, no addresses), ICMPv6; administration only by cable |
| Box itself | WAN | needs DHCP, NTP, Tor (also for updates), Yggdrasil peers and DNS to look them up; not restricted further |

There are two locks between clients and the WAN, and either is enough on its own:

- **Firewall**, see the table.
- **Routing.** Rules in the network configuration (`network.ygb_*`) only let LAN and Yggdrasil reach each other. Anything
  else the box would have to forward is dropped. This also holds while the firewall restarts, or if it does not load at
  all because of a mistake in one of your own rules. Additional networks, such as a VPN, therefore need their own `rule6`
  with a priority below 32700.

If the firewall does not load, [yggbox-guard](../files/etc/init.d/yggbox-guard) sets up a small emergency firewall, so
that administration does not become reachable from the Wi-Fi, Yggdrasil or the WAN. By cable it still works. The mistake
is noted in the system log (`logread -e yggbox-guard`). Redirection to Tor is missing in that state, so clients have
no internet until the mistake is fixed.

If you enable `iperf` under `[test]`, port 5201 is open from Yggdrasil as well. It is meant for the mesh test and off
by default.

Within the LAN, the box filters forged router advertisements, redirects, DHCP replies and neighbour discovery for its own
addresses, see [bridge.nft](../files/etc/yggbox/bridge.nft).

Reachable means worldwide and without NAT in between, see the [trust model](trust-model.md).

The rules are in [firewall](../files/etc/yggbox/firewall), the redirection in
[tor.nft.in](../files/etc/yggbox/tor.nft.in). [bridge.nft](../files/etc/yggbox/bridge.nft) marks packets from the
Wi-Fi so that administration can be limited to the cable.

## Components

Base: OpenWrt 25.12.7 with the official ImageBuilder.

| Task | Package | Note |
|---|---|---|
| Yggdrasil | `yggdrasil`, `luci-proto-yggdrasil` | 0.5.12, as a netifd protocol |
| Tor | `tor` | 0.4.9.18 |
| 802.11s | `wpad-mesh-mbedtls` | replaces `wpad-basic-mbedtls`, which has no mesh support at all |
| Router advertisements | `odhcpd-ipv6only` | part of the standard image; `radvd` is no longer in the feed |
| Separating Wi-Fi from administration | `kmod-nft-bridge` | marks packets in the bridge |
| Administration | `luci` | not included by the ImageBuilder by default |
| Downloading updates | `curl` | through Tor |
| Phone by USB | `kmod-usb-net-*`, `usbmuxd` | only on devices with a USB port; `usbmuxd` is for iPhones |

yggbox adds these programs:

| Program | Task |
|---|---|
| [yggbox-dns](../files/usr/sbin/yggbox-dns) | [resolver](name-resolution.md) for clients |
| [yggbox-gate](../files/usr/sbin/yggbox-gate) | finds and shares [Tor access](tor-and-time.md), restarts a stuck Yggdrasil interface |
| [yggbox-ntp](../files/etc/init.d/yggbox-ntp) | clock and time server, replaces `sysntpd` |
| [yggbox-update](../files/usr/sbin/yggbox-update) | [signed updates](updates.md) |
| [yggbox-guard](../files/etc/init.d/yggbox-guard) | emergency firewall if the normal one does not load |
| [yggbox-tor-state](../files/etc/init.d/yggbox-tor-state) | keeps Tor's entry guards across reboots |
| [10-yggbox-tether](../files/etc/hotplug.d/net/10-yggbox-tether) | gives the network device of a phone a fixed name |
| [status service](../files/usr/share/rpcd/ucode/yggbox) | data for the [LuCI page](administration.md) |
