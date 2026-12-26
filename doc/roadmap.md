# Roadmap

The project began with a note, roughly: "I'm in the mood to tinker again. An image generator for OpenWrt, WRT1900AC,
802.11s, Yggdrasil, radvd, Tor. Clients only get out through Yggdrasil or Tor."

As of 26 December 2026, the software for all milestones exists. "Virtual" means tested in [virtual boxes](testing.md).
**No milestone is
complete until it has passed on hardware, and so far none has.** The hardware tests start as soon as the devices are
available, with the [prerelease 0.0.3](https://github.com/vaultecki/openwrt-yggbox/releases/tag/v0.0.3).

| # | Milestone | Done when | Status |
|---|---|---|---|
| 1 | Mesh test | two boxes, open mesh on both bands next to an access point each, cold start, 24 hours of continuous use; when 5 GHz fails or radar is simulated, traffic continues on 2.4 GHz and returns to 5 GHz | waiting for hardware |
| 2 | Base image | the box boots, LAN and Wi-Fi work | images build, never booted on a device |
| 3 | Yggdrasil | clients on two boxes reach each other directly, administration is closed from there | virtual |
| 4 | Tor and blocking | TCP, DNS and `.onion` go through Tor; a capture at the WAN shows no direct client traffic, not even during boot or with Tor stopped | virtual, including boot in QEMU |
| 5 | Joining the mesh | boxes peer by radio, over several hops and without a WAN connection; clients find each other by `.meshname` | virtual, without radio |
| 6 | Tor without WAN | a box without internet access finds a gateway and switches when it fails | virtual |
| 7 | LuCI page | status and the few settings needed | virtual |
| 8 | Updates | a box installs a signed release and comes back with the same address | virtual, without flashing |

## Before the first stable release (0.1.0)

- pass the milestones on hardware
- offer the source archives of all packages and a list of their licenses with the release
- check the channel choice against the current rules, see [radio](radio.md)

## After the first hardware tests

Both ideas come from [YggMesh](https://github.com/ed-asriyan/YggMesh), a related project under the MIT license. If we use
its code, its copyright notice has to be kept.

- **Internet connection over USB tethering.** A phone at the USB port as an uplink, for boxes without a cable connection.
  This needs USB network drivers for Android and iPhone in the image, and a WAN interface that appears when a phone is
  plugged in. The new interface must be behind the same locks as the WAN port, so that nothing gets past Tor. Only for
  devices with a USB port, which the Cudy does not have.
- **Choosing public peers automatically.** So far the image contains a fixed list. YggMesh fetches lists of public peers
  from several servers, keeps those that a majority of them reports, measures their response times and uses the fastest.
  Peers that fail are replaced while Yggdrasil keeps running, so the mesh stays connected. To be decided for yggbox:
  - Fetch the lists through Tor? The box needs a connection to Tor first, but the servers would not see its address.
  - Measuring contacts many peers directly, and each of them sees the operator's IP address. Perhaps measure only a few
    chosen at random.
  - The fixed list should stay as a fallback, so that the network does not depend on these servers.
  - Switching off public peers has to switch this off as well.

## Open questions

- Readable names through ALFIS? Suggestion: later, after measuring how much RAM it needs.
- Upgrading single packages with `apk` can overwrite our modified Yggdrasil script. A stuck interface is then freed by
  yggbox-gate, but mesh priorities and the switch for public peers stop working. Should yggbox prevent that?
- What happens when a device moves between boxes without noticing, since all of them use the same Wi-Fi name? In the
  virtual test it kept the network of the old box for up to 90 minutes and could not reach that box's clients until it
  reconnected. To be tried with real phones and laptops. Possibly the lifetimes in the router advertisements have to be
  shorter.
- Offer the fix for the [slow start](architecture.md) to the OpenWrt package?
