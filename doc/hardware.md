# Compatible hardware

As of 30 December 2026, OpenWrt 25.12.7. **Only the GL.iNet GL-MT3000 has run yggbox so far**, with 0.0.4: client Wi-Fi,
name resolution and internet through Tor work, the mesh has not been tried. No other device has been tested. The ratings, including "recommended", are based on device data, package lists and driver source
code.

## Requirements

| | Minimum | Recommended | Reason |
|---|---|---|---|
| Wi-Fi | 802.11s and access point at the same time on 2.4 and 5 GHz, DFS | MediaTek with the `mt76` driver | mesh and client Wi-Fi run in parallel |
| RAM | 256 MB | 512 MB or more | Tor and Yggdrasil run all the time |
| Flash | 128 MB | 128 MB or more | room for Tor, Yggdrasil and updates |
| USB port | not needed | one | for a [phone as internet connection](administration.md#a-phone-as-internet-connection) |
| OpenWrt | image in 25.12 | | the generator uses the official ImageBuilder |

RAM and flash are estimates until we have measured them on real hardware.

## Recommended

All devices: target `mediatek/filogic`, Wi-Fi 6 on 2.4 and 5 GHz. According to the driver (`mt7915`), mesh and access
point can share a radio.

| Device | CPU | RAM | Flash | Profile | Note |
|---|---|---|---|---|---|
| **GL.iNet GL-MT3000** (Beryl AX) | 2 × 1.3 GHz | 512 MB | 256 MB | `glinet_gl-mt3000` | reference device, first test passed; small, 5 V over USB-C; USB port for a phone |
| **GL.iNet GL-MT6000** (Flint 2) | 4 × 2.0 GHz | 1 GB | eMMC | `glinet_gl-mt6000` | reference device for many clients; USB port for a phone |
| OpenWrt One | 2 × 1.3 GHz | 1 GB | 256 MB + 16 MB | `openwrt_one` | USB-C (PD) or PoE |
| Cudy TR3000 v1 | 2 × 1.3 GHz | 512 MB | 128 or 256 MB | `cudy_tr3000-v1`, `cudy_tr3000-256mb-v1` | 5 V over USB-C; choose the profile by flash size |
| Cudy WR3000P v1 | 2 × 1.3 GHz | 512 MB | 128 MB | `cudy_wr3000p-v1` | also over PoE |
| Xiaomi Redmi AX6000 | 4 × 2.0 GHz | 512 MB | 128 MB | `xiaomi_redmi-router-ax6000-stock` | check the installation procedure first |
| ASUS TUF-AX6000 | 4 × 2.0 GHz | 512 MB | 256 MB | `asus_tuf-ax6000` | second-hand only |

Ready-made profiles exist in `devices/` for the GL-MT3000, the GL-MT6000 and the Cudy AP3000 Outdoor. For the others,
see [adding a device](building.md#adding-a-device).

## For outdoor use

The GL.iNet devices and the other routers above are indoor devices. Outdoors they need a weatherproof enclosure that
does not block the radio. According to the hardware table, these are built for outdoor use:

| Device | RAM | Flash | Profile | Note |
|---|---|---|---|---|
| **Cudy AP3000 Outdoor** v1 | 256 MB | 128 MB | `cudy_ap3000outdoor-v1` | first choice: same chip as the GL-MT3000, PoE only and a single port; little RAM |
| Edgecore EAP111 | 512 MB | 256 MB | `edgecore_eap111` | same chip, more RAM; second-hand only |
| Zyxel NWA55AXE | 256 MB | 128 MB | target `ramips/mt7621` | weak CPU; [mesh bug on 2.4 GHz](https://github.com/openwrt/openwrt/issues/26335) on channel 11 |
| TP-Link EAP610-Outdoor v1, EAP625-Outdoor HD v1 | 512 MB | 128 MB | target `qualcommax/ipq60xx` | different driver (`ath11k`), mesh still to be checked |

Unsuitable because of 16 MB flash: Wavlink WN573HX1 and HX3, YunCore AX820.

## Should work, with limitations

| Device | RAM | Flash | Profile | Limitation |
|---|---|---|---|---|
| Xiaomi AX3000T | 256 MB | 128 MB | `xiaomi_mi-router-ax3000t` | little RAM; check the installation procedure first |
| Cudy WR3000E / S / H v1 | 256 MB | 128 MB | `cudy_wr3000e-v1`, `…s-v1`, `…h-v1` | little RAM |
| Linksys E8450 / Belkin RT3200 | 512 MB | 128 MB | `linksys_e8450`, `linksys_e8450-ubi` | different target: `mediatek/mt7622` |
| Zyxel WSM20 | 256 MB | 128 MB | `zyxel_wsm20` | weak CPU (MIPS, 880 MHz), little RAM |
| D-Link DAP-X1860 A1 | 256 MB | 128 MB | `dlink_dap-x1860-a1` | like the WSM20; repeater |

## Experimental

| Device | RAM | Flash | Profile | Problem |
|---|---|---|---|---|
| Linksys WRT1900AC v1 | 256 MB | 128 MB | `linksys_wrt1900ac-v1` | mesh only with [free firmware that is still a draft](https://github.com/jbsky/openwrt-mwlwifi) |
| Linksys WRT1900AC v2, WRT1900ACS | 512 MB | 128 MB | `linksys_wrt1900ac-v2`, `linksys_wrt1900acs` | like v1 |
| Qualcomm Wi-Fi 6, e.g. Linksys MX4200, Xiaomi AX3600 | 512 MB or more | 256 MB or more | target `qualcommax/ipq807x` | different driver (`ath11k`), mesh next to an access point still to be checked |
| AVM FRITZ!Box 7530 | 256 MB | 128 MB | `avm_fritzbox-7530` | different driver (`ath10k`), little RAM, still to be checked |

## Not suitable

| Device | Reason |
|---|---|
| **Cudy WR3000 v1** (without a letter) | only 16 MB flash; not to be confused with the WR3000E/S/H/P |
| TP-Link EAP615-Wall v1 | 128 MB RAM, 16 MB flash |
| Ubiquiti UniFi 6 Lite, FRITZ!Box 4040, GL.iNet GL-B1300 | 32 MB flash |

## Known bugs in OpenWrt 25.12

- The standard package `wpad-basic-mbedtls` has no mesh support, not even for an open mesh. A mesh interface then takes
  down the whole radio ([#24625](https://github.com/openwrt/openwrt/issues/24625)). The generator therefore installs
  `wpad-mesh-mbedtls`.
- Mesh on 2.4 GHz does not start on the upper channels with 40 MHz
  ([#26335](https://github.com/openwrt/openwrt/issues/26335)). One report mentions failures with 20 MHz as well
  ([#27211](https://github.com/openwrt/openwrt/issues/27211)). yggbox therefore uses channel 1 with 20 MHz.
- With batman-adv, MT7981 and MT7986 are very slow in a mesh. Plain 802.11s is reportedly not affected
  ([#18703](https://github.com/openwrt/openwrt/issues/18703)). yggbox does not use batman-adv.
- `background_radar` apparently disturbs the access point on MT7981
  ([mt76 #958](https://github.com/openwrt/mt76/issues/958)) and stays off.
- GL-MT6000: reduced download speed on 5 GHz ([mt76 #1214](https://github.com/openwrt/mt76/issues/1214)).

## Adding a device

1. Check the requirements against the [OpenWrt hardware table](https://openwrt.org/toh/start). Mind the revision:
   devices with the same name often differ a lot.
2. Run `iw list` on the device. Under "valid interface combinations", `AP` and `mesh point` must be allowed together.
3. Work through milestones 1 to 5 of the [roadmap](roadmap.md), then list the device as tested, with the date and the
   OpenWrt version.

Sources: OpenWrt hardware table, device profiles of 25.12.7, source code of [mt76](https://github.com/openwrt/mt76).
