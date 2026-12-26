# Radio

> **Not yet tested on hardware.** This page describes the intended behaviour. The virtual tests replace radio links with
> cables, so nothing here has been confirmed on a real radio. See the [roadmap](roadmap.md).

Each box runs two separate meshes, one per band, next to the client Wi-Fi on both radios. Yggdrasil peers over both
and decides which path to use.

| Band | Channel | Width | Purpose |
|---|---|---|---|
| 5 GHz | 100 | 80 MHz | preferred, fast path |
| 2.4 GHz | 1 | 20 MHz | longer range, fallback when 5 GHz fails |

- **Same channels across the network**, otherwise the boxes do not find each other. They therefore apply indoors too.
- **Channel 100 because boxes should work outdoors.** In Germany, 5250–5350 MHz is allowed indoors only, and
  5150–5250 MHz is heavily restricted outdoors at best. 5470–5725 MHz may be used outdoors, with radar detection
  (DFS). Check this against the current rules of the Bundesnetzagentur before publishing images.
- **Radar.** At start-up the radio first listens for 60 seconds. After a radar hit the channel is blocked for
  30 minutes, and 2.4 GHz carries the mesh in the meantime. The box must not stay on another 5 GHz channel but has to
  return to 100. Whether it does is still to be tested on hardware.
- **2.4 GHz on channel 1 with 20 MHz**, because OpenWrt 25.12 has mesh bugs on the upper channels, see
  [hardware](hardware.md#known-bugs-in-openwrt-2512).
- **The country code** is mandatory. Without it, channels, power and radar detection are wrong. Default: `DE`.
- **Priority.** Between two links to the same neighbour, Yggdrasil picks the one with the lower `Priority`: 0 for
  a cable at the WAN port or in the LAN, 1 for 5 GHz, 2 for 2.4 GHz. When 5 GHz failed in the virtual test, switching
  took about 6 seconds. OpenWrt's Yggdrasil script does not pass on `Priority` for multicast, so the image ships an
  extended copy.
- **The price:** mesh and clients share airtime on both bands. Throughput drops with every hop on the same channel.

## Main risk: 802.11s

According to the driver, the reference devices can run mesh and access point at the same time. Only the mesh test will
show whether that is stable in continuous use, so it is the first [milestone](roadmap.md). Yggdrasil can also connect
boxes over the internet, without a mesh.

The Linksys WRT1900AC that started the idea needs free firmware for mesh, which is still a draft. It is therefore
only listed as experimental, see [hardware](hardware.md#experimental).
