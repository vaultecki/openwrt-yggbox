# Applications

yggbox only provides the network. Applications run on the devices connected to it. Most software that supports IPv6 can
be used between them, and some programs are made for Yggdrasil:

- [Projects](https://yggdrasil-network.github.io/projects.html): the official list of software built on Yggdrasil
- [awesome-yggdrasil](https://github.com/ed-asriyan/awesome-yggdrasil): a larger community list of clients, messengers
  and tools
- [Services](https://yggdrasil-network.github.io/services.html): public services to try, run by volunteers

These are independent projects and have not been tested with yggbox. Programs that run a Yggdrasil node of their own
cannot connect it to the box from its LAN or Wi-Fi, but a server [on the same switch](architecture.md) as the box's WAN
port can. Public services are only reachable while the mesh has a connection to the wider Yggdrasil network.

## Preparing for an outage

yggbox keeps local devices connected, but it does not provide any services. If the network should be useful during an
outage, set them up beforehand:

1. Connect a server with the services you need, for example Nextcloud, a chat or a wiki.
2. Give it a fixed address. There are two ways:
   - Connect it to the LAN of a box, leave it there and switch off temporary IPv6 addresses (privacy extensions) on the
     server. The first half of its address comes from the key of the box, which survives updates. With mDNS (Avahi) it
     can also be reached by [name](name-resolution.md#names-between-boxes), as `server.<box>.meshname`.
   - Connect it to the same switch as the WAN port of a box and run Yggdrasil on it, with multicast enabled. Its address
     comes from its own key and does not depend on any box. Several boxes on that switch can all reach it directly.
3. Protect it with HTTPS and a firewall. The Wi-Fi is open, and the server is reachable from the whole Yggdrasil network.
   Certificates that have to be renewed over the internet expire during a long outage.
4. Install apps, create accounts and share the address while the internet still works.
5. Plan backup power for the server and for every box and switch on the way to it.
6. Disconnect the internet once and test everything.
