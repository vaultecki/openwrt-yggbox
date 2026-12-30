# Roadmap

The project began with a note, roughly: "I'm in the mood to tinker again. An image generator for OpenWrt, WRT1900AC,
802.11s, Yggdrasil, radvd, Tor. Clients only get out through Yggdrasil or Tor."

As of 30 December 2026, the software for all milestones exists. "Virtual" means tested in [virtual boxes](testing.md).
**No milestone is complete until it has passed on hardware, and so far none has.** The hardware tests have begun with
one GL-MT3000. Current version: [prerelease 0.0.6](https://github.com/vaultecki/openwrt-yggbox/releases/tag/v0.0.6).

| # | Milestone | Done when | Status |
|---|---|---|---|
| 1 | Mesh test | two boxes, open mesh on both bands next to an access point each, cold start, 24 hours of continuous use; when 5 GHz fails or radar is simulated, traffic continues on 2.4 GHz and returns to 5 GHz | waiting for a second device |
| 2 | Base image | the box boots, LAN and Wi-Fi work | boots on a GL-MT3000, client Wi-Fi works; LAN by cable not tried yet |
| 3 | Yggdrasil | clients on two boxes reach each other directly, administration is closed from there | virtual |
| 4 | Tor and blocking | TCP, DNS and `.onion` go through Tor; a capture at the WAN shows no direct client traffic, not even during boot or with Tor stopped | virtual, including boot in QEMU; TCP and DNS through Tor also on a GL-MT3000 |
| 5 | Joining the mesh | boxes peer by radio, over several hops and without a WAN connection; clients find each other by `.meshname` | virtual, without radio |
| 6 | Tor without WAN | a box without internet access finds a gateway and switches when it fails | virtual |
| 7 | LuCI page | status and the few settings needed | virtual |
| 8 | Updates | a box installs a signed release and comes back with the same address | virtual, without flashing |

## Before the first stable release (0.1.0)

- pass the milestones on hardware
- offer the source archives of all packages and a list of their licenses with the release
- clarify whether a fixed channel is allowed in the radar range, see [radio](radio.md#rules-in-germany)
- find out on hardware whether the driver takes the antenna gain into account

## After the first hardware tests

This idea comes from [YggMesh](https://github.com/ed-asriyan/YggMesh), a related project under the MIT license. If we
use its code, its copyright notice has to be kept.

- **Choosing public peers automatically.** So far the image contains a fixed list. YggMesh fetches lists of public peers
  from several servers, keeps those that a majority of them reports, measures their response times and uses the fastest.
  Peers that fail are replaced while Yggdrasil keeps running, so the mesh stays connected. To be decided for yggbox:
  - Fetch the lists through Tor? The box needs a connection to Tor first, but the servers would not see its address.
  - Measuring contacts many peers directly, and each of them sees the operator's IP address. Perhaps measure only a few
    chosen at random.
  - The fixed list should stay as a fallback, so that the network does not depend on these servers.
  - Switching off public peers has to switch this off as well.

## Ideas

Not decided and not scheduled.

- **Tor Browser without detours.** Programs with their own Tor [do not connect](name-resolution.md#programs-with-their-own-tor)
  behind a box by default. Boxes already offer each other a proxy that only connects to Tor relays. It could be opened
  to the box's own LAN and Wi-Fi as well. In Tor Browser, one would enter `[fd79:6762:6f78::1]:9055` as HTTP/HTTPS
  proxy, the same at every box. Traffic would go through Tor only once, and the operator of the box could not see which
  sites are visited. In a virtual test, the Tor program from Tor Browser connected through the proxy of another box.
  To be solved:
  - A box without internet access has to pass these connections on to its gateway.
  - The limits per node have to work for devices in the LAN too.
  - The operator's switch for sharing Tor access: should it apply here as well?

## Open questions

- Readable names through ALFIS? Suggestion: later, after measuring how much RAM it needs.
- Upgrading single packages with `apk` can overwrite our modified Yggdrasil script. A stuck interface is then freed by
  yggbox-gate, but mesh priorities and the switch for public peers stop working. Should yggbox prevent that?
- Do [Android phones and iPhones](administration.md#a-phone-as-internet-connection) work at the USB port? In the virtual
  test it was a simulated device.
- Do real phones and laptops [move between boxes](architecture.md) as smoothly as the client in the virtual test? To be
  tried with two boxes. Clients of the previous box stay unreachable for up to six minutes, because the device still takes
  them for local.
- Offer the fix for the [slow start](architecture.md) to the OpenWrt package?
