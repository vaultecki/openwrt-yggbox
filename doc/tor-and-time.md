# Tor and time without internet access

> **Not yet tested on hardware.** Finding, sharing and switching gateways is tested with virtual boxes and the live Tor network.
> A box with its own internet connection sets its clock in the virtual test since 0.0.6. Earlier versions did not, which
> showed on the first real router. Setting it from other boxes is untested. See the [roadmap](roadmap.md).

In a community network many boxes have no internet connection of their own. Each box still runs its own Tor client.
The service [yggbox-gate](../files/usr/sbin/yggbox-gate) finds a way out for it.

- **A gateway** is a box whose Tor runs over its own internet connection. On its Yggdrasil address it offers a proxy
  that only connects to Tor relays from the current directory. It is not general internet access.
- **Finding.** Every 30 seconds each box asks its direct neighbours (UDP 9054). They name the gateways they know,
  with distance and age. This way, word of a gateway spreads up to 8 boxes. After 3 minutes without a sign of life
  it is forgotten.
- **Checking.** Neighbours can lie. A gateway only counts once it has confirmed directly that it is one, and only then it
  is shown and passed on. No neighbour can fill more than its share of the list.
- **Choosing.** The box's own connection comes first, then the gateway that
  failed least, and among equals the nearest. Before a switch, all are asked, and only those that answer are considered. The box stays with it until it
  fails, because every switch cuts running connections.
- **Switching.** What counts is whether Tor actually gets answers. If there are none for 90 seconds, or the gateway
  itself does not respond for 30 seconds, the next one is tried and the old one is skipped for 10 minutes. Each further failure doubles
  that, up to 2 hours, and 10 minutes without a failure make up for one. If a path
  silently stops working, this only shows once Tor sends something, so it takes a little longer. A box whose own
  internet connection fails also switches to others this way.
- **A Tor that hangs.** If the Tor process does not answer for 30 seconds, it is restarted, at most every 10 minutes.
- **Limits.** At most 100 connections per gateway and 12 per node, no matter which of its addresses it uses. To stop
  sharing your connection, set `share = false` under `[tor]` or switch it off in LuCI.

## Time

Most routers have no battery-backed clock, and Tor needs the correct time. Boxes with internet access use the usual NTP
servers, the others ask up to three known gateways. Yggdrasil itself does not need a correct clock, so finding a
gateway works before the time is set.

Clients always get the time from their box. It announces itself by DHCPv6, and queries to other time servers end up at
the box as well.

A malicious box can hand out a wrong time. The box therefore checks it against Tor's directory (the consensus). It is
signed by Tor's directory authorities and dated, so a neighbour can hold it back but not forge it. Tor accepts it even
with a wrong clock; measured were 30 days behind and 2 days ahead.

- Without internet access, the box starts with its own clock. After power-up it shows roughly the time of the last file
  change. If Tor gets no directory within 30 seconds, the times of the known gateways are tried one after another, in
  the end the time at which Tor last worked.
- As soon as there is a directory, it decides: a wrong clock is corrected, and boxes whose time does not fit are no
  longer used as time servers. They can still serve as gateways.
- The clock is only turned back while Tor does not work, because a single relay could send an old directory.

This also helps boxes whose internet connection blocks NTP. After a correction the clock can be up to about three hours
behind, until an honest time server sets it exactly.

## Checking

The [LuCI page](administration.md) shows the current state, as does `cat /tmp/yggbox/status` on the box.
