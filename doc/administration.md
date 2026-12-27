# Administration

> **Not yet tested on hardware.** The page was operated in a browser against a virtual box with made-up radio data. Whether
> PPPoE and transmit power take effect is still open. See the [roadmap](roadmap.md).

## Access

LuCI and SSH are available by cable only, not from the Wi-Fi and not from the Yggdrasil network.

| Device | Address |
|---|---|
| normal | `http://[fd79:6762:6f78::1]/` on a LAN port |
| with a single network port, such as the Cudy AP3000 Outdoor | its address in the home network, or `http://192.168.74.1/` with a computer connected directly |

With a direct connection to a single-port box, give the computer an address such as `192.168.74.2/24` yourself; the box
does not hand out any there. The home network of such a box can reach its administration too.

The password is empty after flashing. Until you set one, LuCI offers nothing but the page for doing so. Set it right
away: before that, anyone with a cable can. SSH also accepts the empty password until then, by cable only.

The client Wi-Fi is open and called `open_ygg`, unless you set another name when [building](building.md#settings).

## A phone as internet connection

Boxes with a USB port (GL-MT3000 and GL-MT6000, not the Cudy) can use the mobile connection of a phone:

1. Connect the phone to the USB port of the box with a data cable.
2. Android: Settings → Network → Hotspot and tethering → USB tethering. iPhone: switch on the personal hotspot and
   confirm that the phone trusts the computer.
3. The status page shows "Phone by USB" as internet connection.

- As long as it is plugged in, the phone is preferred over the WAN port, even if both work. For IPv6 both may be used.
- The same rules apply as at the WAN port: clients get out only through Tor or Yggdrasil, and the phone does not reach
  the administration.
- **Mind your data volume.** Tor for the clients of this box, and by default also for boxes without internet access,
  runs through the phone. You can switch off sharing on the settings page. Yggdrasil traffic of others can pass through
  as well, unless you switch off public peers.
- Mobile modems that act as a USB network card should work too.

Tested in a virtual box with a simulated USB network device only, not with a real phone.

## The yggbox page

It opens after login and is all you normally need. It follows the language set in LuCI, by default
that of the browser: English, or German through [po/de.po](../po/de.po).

| Status | Settings |
|---|---|
| neighbours at the WAN port, in LAN and Wi-Fi and in the mesh, with signal and active path | name of the box |
| internet connection in use, the box's Yggdrasil address, network and Meshname | internet connection: DHCP, PPPoE, static or none |
| Tor: ready or not, path in use, clock checked or not, known gateways | public Yggdrasil peers on/off |
| radio: channel, radar block, wrong channel | share Tor access on/off |
| version, search for and install updates | automatic updates on/off |
| RAM, uptime | transmit power |
| | links to password, SSH keys, backup and update, reboot |

SSID, mesh ID and channels are only displayed. Changing the mesh ID or a channel cuts the box off from the network.
The page offers no way to switch off the firewall or the redirection to Tor.

The regular LuCI interface remains available for advanced users. It can change anything, including the protections.

## Where things are

- Files: [status service](../files/usr/share/rpcd/ucode/yggbox) and
  [pages](../files/www/luci-static/resources/view/yggbox/)
- Your own firewall rules go into `/etc/config/firewall` or LuCI. Sections named `ygb_*` belong to yggbox and are
  replaced by every update. If a mistake keeps the firewall from loading, clients are offline, but administration by
  cable still works, see [architecture](architecture.md#firewall-rules).
- Your own Tor settings go into files in `/etc/tor/torrc.d/`.
- See [updates](updates.md#what-survives-an-update) for what is kept.
