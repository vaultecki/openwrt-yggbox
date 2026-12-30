# Name resolution

Clients get the box as their DNS server. After that, the destination address alone decides which way a connection
takes.

| Name | Resolved by | Answer | Path |
|---|---|---|---|
| `printer.local` | the client itself, by mDNS | address in the LAN | LAN |
| `laptop.<box>.meshname` | DNS of the target box, over Yggdrasil | `300::/8` | Yggdrasil |
| public name with a Yggdrasil address | Tor `DNSPort` | `200::/7` | Yggdrasil |
| `example.org`, `github.com` | Tor | virtual IPv6 address | `TransPort`, Tor |
| `xyz.onion` | Tor | virtual IPv6 address | `TransPort`, Tor |

**Tor translates between IPv6 and IPv4.** For every ordinary name the client gets a virtual IPv6 address. Tor
remembers the name behind it and hands it to the exit when the client connects. The exit continues over IPv4 or
IPv6. NAT64 and DNS64 are not needed.

## The resolver

A small resolver of our own ([yggbox-dns](../files/usr/sbin/yggbox-dns), written in `ucode`) decides per query:

1. `.meshname`: ask the box in charge.
2. `.onion`: pass to Tor's `DNSPort`, which assigns a virtual address itself (`AutomapHostsOnResolve`).
3. Anything else: ask Tor's `DNSPort` for AAAA. An answer within `200::/7` goes to the client unchanged. Otherwise the
   resolver gets a virtual address over Tor's control connection with `MAPADDRESS ::=name`.
4. Queries for A get an empty answer. Local suffixes such as `.lan` never leave the box.

Tor's own automapping for all names is not enough, because it would hide Yggdrasil addresses. The settings are in
[torrc](../files/etc/yggbox/torrc), the redirection in [tor.nft.in](../files/etc/yggbox/tor.nft.in).

The resolver keeps at most 4096 mappings and drops the ones unused for longest. They are all lost when Tor restarts,
so answers are valid for only 60 seconds. Tor works in RAM. Its entry guards are saved to flash at most once a day so
that they survive reboots.

## Names between boxes

The [Meshname protocol](https://github.com/zhoreeq/meshname/blob/master/protocol.md) needs no central party. `<box>`
is the Yggdrasil address of the box in Base32, and the resolver works out from it which box to ask. The names are
ugly, but they work in isolated islands and cannot be forged without taking over the Yggdrasil address.

For `laptop.<box>.meshname`, the target box asks for `laptop.local` in its LAN by mDNS. Devices do not have to
register anywhere, but they must speak mDNS (Avahi, Bonjour). Only addresses from the box's own network are passed on.

Readable names such as `.ygg` are offered by [ALFIS](https://github.com/Revertron/Alfis) through a blockchain. That is
a possible later option.

## Pitfalls

- If a public name points to a Yggdrasil address, the destination sees the client's Yggdrasil address. A website can
  use this to link a visit through Tor to that address.
- Firefox blocks `.onion` itself until `network.dns.blockDotOnion` is set to `false`. Other programs do the same
  (RFC 7686). Tor Browser is no way around this, see [below](#programs-with-their-own-tor).
- A browser with its own DNS over HTTPS still goes through Tor, but knows neither `.onion` nor `.meshname`. The box
  rejects DNS over TLS (port 853).
- Tor resolves only A, AAAA and PTR, so there are no MX, TXT or SRV records.
- mDNS stays within the LAN and is not forwarded into the mesh.
- One device can have at most 40 queries waiting at the same time and send about 100 per second. Beyond that it gets
  `SERVFAIL` or no answer.

## Programs with their own Tor

Tor Browser and OnionShare do not use the box's Tor. They start one of their own, and with its default settings it
**does not connect** behind a box:

- It contacts Tor relays by their IPv4 addresses, and there is no IPv4 in the LAN.
- IPv6 does not help. The box sends the connection through Tor, and Tor exits refuse
  [connections back to relays](https://spec.torproject.org/param-spec.html) (`allow-network-reentry`).

Tested on 30 December 2026 with the Tor program and the built-in bridges of Tor Browser 16.0.4, behind a virtual box
and through the live Tor network. The browser itself and OnionShare were not tested.

| Connection | Result |
|---|---|
| default | fails, no IPv4 |
| relays by IPv6 only | fails, the exits close the connection |
| built-in bridge obfs4 | fails, its bridges have IPv4 addresses |
| built-in bridge Snowflake | fails, it needs UDP |
| built-in bridge meek | connects, because it uses HTTPS to a name |

So in Tor Browser, choose the built-in bridge **meek** in the connection settings. It is slow, because everything goes
through Tor twice. The Tor Project advises against Tor through Tor in general.

An ordinary browser needs none of this and reaches websites through the box's Tor. It lacks Tor Browser's protection
against fingerprinting, though, and the operator of the box can see which sites are visited.
