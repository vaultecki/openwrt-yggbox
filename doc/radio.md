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
- **Channel 100 because boxes should work outdoors**, see the [rules](#rules-in-germany). With 80 MHz it occupies
  5490–5570 MHz. That is outside the weather radar range (5600–5650 MHz), where listening before the start takes much
  longer.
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

## Rules in Germany

Checked on 26 December 2026 against the general assignments of the Bundesnetzagentur,
[136/2022, amended by 49/2023](https://www.bundesnetzagentur.de/DE/Fachthemen/Telekommunikation/Frequenzen/Allgemeinzuteilungen/_DL/MobilfunkDectWlanCBFunk/vfg136_2022.pdf?__blob=publicationFile&v=2)
for 5 GHz (valid until the end of 2032) and
[91/2025](https://www.bundesnetzagentur.de/DE/Fachthemen/Telekommunikation/Frequenzen/Allgemeinzuteilungen/_DL/vfg91_2025.pdf?__blob=publicationFile&v=3)
for 2.4 GHz. This is our reading, not legal advice. Whoever operates a box is responsible for it.

| Range | Channels | Outdoors | Limit (EIRP) | In the image |
|---|---|---|---|---|
| 2400–2483.5 MHz | 1–13 | yes | 100 mW (20 dBm) | 20 dBm |
| 5150–5250 MHz | 36–48 | not on a fixed antenna or structure | 200 mW (23 dBm) | 23 dBm |
| 5250–5350 MHz | 52–64 | no | 200 mW, half without power control | 20 dBm, radar detection |
| **5470–5725 MHz** | **100**–140 | **yes** | 1 W, 500 mW (27 dBm) without power control | 27 dBm, radar detection |

- **Channels 100 and 1 are suitable**, indoors and outdoors.
- **Subtract the antenna gain.** The limits apply to what leaves the antenna. OpenWrt does not know the antenna and may
  transmit too strongly. Set the [transmit power](administration.md) to the limit minus the gain in dBi. Shops list the
  Cudy AP3000 Outdoor with 4 dBi at 2.4 GHz and 6 dBi at 5 GHz, which means at most 16 and 21 dBm.
- **Radar detection must stay on.** Do not change the country to get around it. If military radar is disturbed, the box
  has to be switched off at once.
- **Not in vehicles.** On these channels, devices in cars may only be clients of a fixed station.
- **Open point: the fixed channel.** The rules say that automatic channel selection should pick every channel with the
  same probability. All boxes of a mesh have to share one, though, so it is fixed here, as in other 802.11s networks on
  these channels. We have not found a clear statement on whether that is allowed.

## Main risk: 802.11s

According to the driver, the reference devices can run mesh and access point at the same time. Only the mesh test will
show whether that is stable in continuous use, so it is the first [milestone](roadmap.md). Yggdrasil can also connect
boxes over the internet, without a mesh.

The Linksys WRT1900AC that started the idea needs free firmware for mesh, which is still a draft. It is therefore
only listed as experimental, see [hardware](hardware.md#experimental).
