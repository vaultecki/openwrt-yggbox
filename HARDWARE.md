# Kompatible Hardware

Stand: 25.12.2026, OpenWrt 25.12.7. **Mit yggbox selbst ist noch kein Gerät getestet.** Die Einstufung
beruht auf Gerätedaten, Paketlisten und Treibercode.

## Anforderungen

| | Minimum | Empfohlen | Grund |
|---|---|---|---|
| WLAN | 802.11s und Access Point gleichzeitig auf 2,4 und 5 GHz, DFS | MediaTek mit Treiber `mt76` | Mesh und Client-WLAN laufen parallel |
| RAM | 256 MB | ab 512 MB | Tor und Yggdrasil laufen dauerhaft |
| Flash | 128 MB | ab 128 MB | Platz für Tor, Yggdrasil und Updates |
| OpenWrt | Image in 25.12 | | der Generator nutzt den offiziellen ImageBuilder |

RAM und Flash sind Schätzungen, bis wir sie auf echter Hardware gemessen haben.

## Empfohlen

Alle Geräte: Target `mediatek/filogic`, WLAN 6 auf 2,4 und 5 GHz. Laut Treiber (`mt7915`) sind Mesh und
Access Point auf demselben Radio möglich.

| Gerät | CPU | RAM | Flash | Profil | Bemerkung |
|---|---|---|---|---|---|
| **GL.iNet GL-MT3000** (Beryl AX) | 2 × 1,3 GHz | 512 MB | 256 MB | `glinet_gl-mt3000` | Referenzgerät; klein, 5 V über USB-C |
| **GL.iNet GL-MT6000** (Flint 2) | 4 × 2,0 GHz | 1 GB | eMMC | `glinet_gl-mt6000` | Referenzgerät für viele Clients |
| OpenWrt One | 2 × 1,3 GHz | 1 GB | 256 MB + 16 MB | `openwrt_one` | USB-C (PD) oder PoE |
| Cudy TR3000 v1 | 2 × 1,3 GHz | 512 MB | 128 oder 256 MB | `cudy_tr3000-v1`, `cudy_tr3000-256mb-v1` | 5 V über USB-C; Profil nach Flash-Größe wählen |
| Cudy WR3000P v1 | 2 × 1,3 GHz | 512 MB | 128 MB | `cudy_wr3000p-v1` | auch über PoE |
| Xiaomi Redmi AX6000 | 4 × 2,0 GHz | 512 MB | 128 MB | `xiaomi_redmi-router-ax6000-stock` | Installation vorher prüfen |
| ASUS TUF-AX6000 | 4 × 2,0 GHz | 512 MB | 256 MB | `asus_tuf-ax6000` | nur noch gebraucht |

## Für draußen

Die GL.iNet-Geräte und die übrigen Router oben sind Innengeräte. Draußen brauchen sie ein wetterfestes
Gehäuse, das den Funk nicht abschirmt. Laut Hardwaretabelle für außen gebaut sind:

| Gerät | RAM | Flash | Profil | Bemerkung |
|---|---|---|---|---|
| **Cudy AP3000 Outdoor** v1 | 256 MB | 128 MB | `cudy_ap3000outdoor-v1` | erste Wahl: gleicher Chip wie GL-MT3000, nur PoE und nur ein Anschluss; wenig RAM |
| Edgecore EAP111 | 512 MB | 256 MB | `edgecore_eap111` | gleicher Chip, mehr RAM; nur noch gebraucht |
| Zyxel NWA55AXE | 256 MB | 128 MB | Target `ramips/mt7621` | schwache CPU; [Mesh-Fehler auf 2,4 GHz](https://github.com/openwrt/openwrt/issues/26335) bei Kanal 11 |
| TP-Link EAP610-Outdoor v1, EAP625-Outdoor HD v1 | 512 MB | 128 MB | Target `qualcommax/ipq60xx` | anderer Treiber (`ath11k`), Mesh noch zu prüfen |

Ungeeignet wegen 16 MB Flash: Wavlink WN573HX1 und HX3, YunCore AX820.

## Sollte gehen, mit Einschränkungen

| Gerät | RAM | Flash | Profil | Einschränkung |
|---|---|---|---|---|
| Xiaomi AX3000T | 256 MB | 128 MB | `xiaomi_mi-router-ax3000t` | wenig RAM; Installation vorher prüfen |
| Cudy WR3000E / S / H v1 | 256 MB | 128 MB | `cudy_wr3000e-v1`, `…s-v1`, `…h-v1` | wenig RAM |
| Linksys E8450 / Belkin RT3200 | 512 MB | 128 MB | `linksys_e8450`, `linksys_e8450-ubi` | anderes Target: `mediatek/mt7622` |
| Zyxel WSM20 | 256 MB | 128 MB | `zyxel_wsm20` | schwache CPU (MIPS, 880 MHz), wenig RAM |
| D-Link DAP-X1860 A1 | 256 MB | 128 MB | `dlink_dap-x1860-a1` | wie WSM20; Repeater |

## Experimentell

| Gerät | RAM | Flash | Profil | Problem |
|---|---|---|---|---|
| Linksys WRT1900AC v1 | 256 MB | 128 MB | `linksys_wrt1900ac-v1` | Mesh nur mit [freier Firmware im Entwurfsstadium](https://github.com/jbsky/openwrt-mwlwifi) |
| Linksys WRT1900AC v2, WRT1900ACS | 512 MB | 128 MB | `linksys_wrt1900ac-v2`, `linksys_wrt1900acs` | wie v1 |
| Qualcomm WLAN 6, z. B. Linksys MX4200, Xiaomi AX3600 | ab 512 MB | ab 256 MB | Target `qualcommax/ipq807x` | anderer Treiber (`ath11k`), Mesh neben Access Point noch zu prüfen |
| AVM FRITZ!Box 7530 | 256 MB | 128 MB | `avm_fritzbox-7530` | anderer Treiber (`ath10k`), wenig RAM, noch zu prüfen |

## Nicht geeignet

| Gerät | Grund |
|---|---|
| **Cudy WR3000 v1** (ohne Buchstaben) | nur 16 MB Flash; nicht mit WR3000E/S/H/P verwechseln |
| TP-Link EAP615-Wall v1 | 128 MB RAM, 16 MB Flash |
| Ubiquiti UniFi 6 Lite, FRITZ!Box 4040, GL.iNet GL-B1300 | 32 MB Flash |

## Bekannte Fehler in OpenWrt 25.12

- Das Standardpaket `wpad-basic-mbedtls` kann kein Mesh, auch kein offenes. Ein Mesh-Interface legt dann
  das ganze Radio lahm ([#24625](https://github.com/openwrt/openwrt/issues/24625)). Der Generator muss
  `wpad-mesh-mbedtls` einbauen.
- Mesh auf 2,4 GHz startet auf oberen Kanälen mit 40 MHz nicht
  ([#26335](https://github.com/openwrt/openwrt/issues/26335)). Ein Bericht nennt Ausfälle auch bei 20 MHz
  ([#27211](https://github.com/openwrt/openwrt/issues/27211)). yggbox nimmt deshalb Kanal 1 mit 20 MHz.
- Bei batman-adv sind MT7981 und MT7986 im Mesh sehr langsam, reines 802.11s ist laut Bericht nicht betroffen
  ([#18703](https://github.com/openwrt/openwrt/issues/18703)). yggbox benutzt kein batman-adv.
- `background_radar` stört auf MT7981 offenbar den Access Point
  ([mt76 #958](https://github.com/openwrt/mt76/issues/958)) und bleibt aus.
- GL-MT6000: verringerter Download auf 5 GHz ([mt76 #1214](https://github.com/openwrt/mt76/issues/1214)).

## Gerät hinzufügen

1. Anforderungen anhand der [OpenWrt-Hardwaretabelle](https://openwrt.org/toh/start) prüfen. Revision
   beachten, gleichnamige Geräte unterscheiden sich oft stark.
2. `iw list` auf dem Gerät: Unter „valid interface combinations“ müssen `AP` und `mesh point`
   gemeinsam erlaubt sein.
3. Meilensteine 1 bis 5 aus der [README](README.md) durchlaufen, dann mit Datum und
   OpenWrt-Version als getestet eintragen.

Quellen: OpenWrt-Hardwaretabelle, Geräteprofile von 25.12.7, Quellcode von
[mt76](https://github.com/openwrt/mt76).
