# Trust model

Anyone may join, including people with bad intentions. The network checks and blocks nobody. Boxes and clients have to
protect themselves.

| Who you meet | What they can do | What protects you |
|---|---|---|
| Participant in the Yggdrasil network | contact clients directly, worldwide if public peers are used | only the device's own firewall. NAS boxes, printers and the like do not belong in this network |
| Neighbour in the mesh, in the LAN or Wi-Fi, or on the same switch | drop or slow down traffic, observe volume and timing | Yggdrasil encrypts what boxes exchange. Against disruption only another path helps |
| Box offering Tor access | see which box has how much Tor traffic and when; report false gateways or distances to attract traffic or lead it nowhere | Tor verifies its relays itself, so the box cannot read along. On failure your box switches. Invented gateways are sorted out because they do not answer. Someone who runs many that answer but lead nowhere can still delay the search |
| Box providing the time | give boxes without internet access a wrong time | the box compares every time with the signed [Tor directory](tor-and-time.md#time) and ignores what does not fit. Up to a day ahead and about three hours behind go unnoticed. Until Tor has connected for the first time, the box may try a wrong time for about half a minute |
| Guest using your Tor access | reach Tor relays through the operator's connection | relays only, limited connections, can be switched off. The internet sees the address of a Tor exit |
| Whoever built or published the image | everything the operator can do, on every box with that image, and again with every update | [build the image yourself](building.md), with your own key and update source |
| Operator of the box you use | see everything that is not encrypted end to end, and change the software | HTTPS, Yggdrasil on your own device. Tor Browser only [with a bridge](name-resolution.md#programs-with-their-own-tor) |
| Another client on the same box | pose as a third client and read or change its traffic with others in the LAN (forged neighbour discovery) | the box prevents clients from posing as the router, but not as each other. HTTPS or SSH between devices, or a direct Yggdrasil connection |
| Someone within radio range | read the open Wi-Fi, or set up one with the same name but without Tor | the same. The name "open_ygg" proves nothing |

**For operators:** guests never reach the internet with the IP address of your connection. LAN and Wi-Fi are not
forwarded to the WAN, whether or not the radio link is encrypted.

## Updates

A box only installs images signed with one of the keys in its current image. Whoever holds the private key can
therefore take over every one of those boxes. The server, usually GitHub, does not have to be trusted: it cannot slip
in anything or roll back to an old version, but it can withhold new ones. The box downloads through Tor, so the server
does not learn its IP address. An update source inside the Yggdrasil network is contacted directly and sees the box's
Yggdrasil address.

By default a box installs nothing on its own. An operator who never updates keeps running an openly reachable box
with known holes. Details: [updates](updates.md).

## Logging

yggbox does not record which names clients look up or where they connect. The system log is kept in RAM only, is not
sent anywhere and is gone after a reboot. It is not completely empty, though: the Wi-Fi service normally notes the MAC
addresses of devices that join and leave. An operator can also record more at any time.

## Limits

- DNS and time are limited for each device in the LAN, so one device cannot block the others. On an open Wi-Fi, though,
  someone can pretend to be many devices.
- DNS, time and Tor access are rate-limited per node and in total. New Yggdrasil nodes cost nothing, though: someone
  using many of them can still use up the totals, so that other boxes get no answers. The box itself and its LAN keep
  working.
- Transparent Tor hides the IP address but does not make anyone anonymous. Browser fingerprints, logins and app
  identifiers remain. Tor Browser protects against much of that, but behind a box it does not connect
  [without extra settings](name-resolution.md#programs-with-their-own-tor).
- Devices without IPv6 do not work. Neither do programs with hard-coded IPv4 addresses, because Tor only translates
  names.
- UDP does not go through Tor, so QUIC, VoIP, many games and VPNs do not work. The box itself provides NTP.
- The internet provider of a box with a WAN connection sees that Tor and Yggdrasil are in use. With a phone at the USB
  port, that is its mobile provider.
- At its WAN port, a box announces its Yggdrasil key so that neighbours find it. Everyone in that network can see it and
  connect to its Yggdrasil, as in the mesh.
- Only the local network works entirely without outside infrastructure. Tor needs its directory servers, and distant
  mesh islands need Yggdrasil peers on the internet.
