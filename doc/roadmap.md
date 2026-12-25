# Roadmap

The project began with a note, roughly: "I'm in the mood to tinker again. An image generator for OpenWrt, WRT1900AC,
802.11s, Yggdrasil, radvd, Tor. Clients only get out through Yggdrasil or Tor."

As of 25 December 2026, the software for all milestones exists. "Virtual" means tested in [virtual boxes](testing.md).
**No milestone is
complete until it has passed on hardware, and so far none has.** The hardware tests start as soon as the devices are
available.

| # | Milestone | Done when | Status |
|---|---|---|---|
| 1 | Mesh test | two boxes, open mesh on both bands next to an access point each, cold start, 24 hours of continuous use; when 5 GHz fails or radar is simulated, traffic continues on 2.4 GHz and returns to 5 GHz | waiting for hardware |
| 2 | Base image | the box boots, LAN and Wi-Fi work | images build, never booted on a device |
| 3 | Yggdrasil | clients on two boxes reach each other directly, administration is closed from there | virtual |
| 4 | Tor and blocking | TCP, DNS and `.onion` go through Tor; a capture at the WAN shows no direct client traffic, not even during boot or with Tor stopped | virtual, except during boot |
| 5 | Joining the mesh | boxes peer by radio, over several hops and without a WAN connection; clients find each other by `.meshname` | virtual, without radio |
| 6 | Tor without WAN | a box without internet access finds a gateway and switches when it fails | virtual |
| 7 | LuCI page | status and the few settings needed | virtual |
| 8 | Updates | a box installs a signed release and comes back with the same address | virtual, without flashing |

## Before the first release

- pass the milestones on hardware
- create the signing key and enter it in `yggbox.toml`
- switch off `iperf` once the mesh test is done
- check the channel choice against the current rules, see [radio](radio.md)

## Open questions

- Readable names through ALFIS? Suggestion: later, after measuring how much RAM it needs.
- Can a box detect a wrong time from malicious boxes, for example by comparing it with the Tor directory?
- Upgrading single packages with `apk` can overwrite our modified Yggdrasil script. Should yggbox prevent that?
