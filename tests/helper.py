#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
"""Kleine Gegenstellen für tests/tor.sh: Proxy ins Internet, mDNS-Gerät, DNS-Abfrage."""
import ipaddress
import os
import socket
import struct
import sys
import threading
import time


def pipe(a, b):
    try:
        while data := a.recv(65536):
            b.sendall(data)
    except OSError:
        pass
    for s in (a, b):
        try:
            s.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass


def both(a, b):
    threading.Thread(target=pipe, args=(a, b), daemon=True).start()
    pipe(b, a)


def serve(listener, handler):
    while True:
        conn, _ = listener.accept()
        threading.Thread(target=handler, args=(conn,), daemon=True).start()


def connect_proxy(path):
    """CONNECT-Proxy am Unix-Socket, läuft außerhalb der Namespaces."""
    def handle(conn):
        head = b""
        while b"\r\n\r\n" not in head:
            data = conn.recv(4096)
            if not data:
                return
            head += data
        host, port = head.split()[1].decode().rsplit(":", 1)
        try:
            out = socket.create_connection((host.strip("[]"), int(port)), 10)
        except OSError:
            conn.sendall(b"HTTP/1.0 502 Fehler\r\n\r\n")
            conn.close()
            return
        out.settimeout(None)
        conn.sendall(b"HTTP/1.0 200 OK\r\n\r\n")
        both(conn, out)

    s = socket.socket(socket.AF_UNIX)
    s.bind(path)
    s.listen(128)
    serve(s, handle)


def forward(addr, port, path):
    """Leitet einen TCP-Port im Test-WAN an den Unix-Socket weiter."""
    def handle(conn):
        out = socket.socket(socket.AF_UNIX)
        out.connect(path)
        both(conn, out)

    serve(socket.create_server((addr, int(port)), backlog=128), handle)


def encode(name):
    return b"".join(bytes([len(x)]) + x.encode() for x in name.split(".")) + b"\0"


def mdns(name, *addrs):
    """Antwortet auf mDNS-Fragen nach name.local, wie Avahi oder Bonjour."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.bind(("::", 5353))
    group = ipaddress.ip_address("ff02::fb").packed
    s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_JOIN_GROUP,
                 group + struct.pack("@I", socket.if_nametoindex("eth0")))
    want = encode(name + ".local")
    while True:
        q, peer = s.recvfrom(2000)
        if want in q.lower():
            rr = b"".join(want + struct.pack(">HHIH", 28, 1, 10, 16) + ipaddress.ip_address(a).packed for a in addrs)
            s.sendto(q[:2] + struct.pack(">HHHHH", 0x8400, 1, len(addrs), 0, 0) + q[12:] + rr, peer)


def query(server, name, qtype="AAAA"):
    """Gibt 'rcode adresse ...' aus."""
    q = os.urandom(2) + struct.pack(">HHHHH", 256, 1, 0, 0, 0) + encode(name) + struct.pack(">HH", {"A": 1, "AAAA": 28}[qtype], 1)
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.settimeout(6)
    s.connect((server, 53))
    for _ in range(3):
        s.send(q)
        try:
            r = s.recv(2000)
        except OSError:
            continue
        n = struct.unpack(">H", r[6:8])[0]
        out = [str(ipaddress.ip_address(r[len(q) + 28 * i + 12:][:16])) for i in range(n)]
        print(r[3] & 15, *out)
        return
    print("keine Antwort")


def transparent(path):
    """Nimmt per nft umgeleitete Verbindungen an und reicht sie über connect_proxy weiter."""
    def handle(c):
        port, host = struct.unpack("!2xH4s8x", c.getsockopt(socket.SOL_IP, 80, 16))
        u = socket.socket(socket.AF_UNIX)
        u.connect(path)
        u.sendall(f"CONNECT {socket.inet_ntoa(host)}:{port} HTTP/1.0\r\n\r\n".encode())
        head = b""
        while b"\r\n\r\n" not in head:
            d = u.recv(1)
            if not d:
                return c.close()
            head += d
        if b" 200" not in head.split(b"\r\n")[0]:
            return c.close()
        def copy(x, y):
            try:
                while d := x.recv(65536):
                    y.sendall(d)
            except OSError:
                pass
            for z in (x, y):
                try:
                    z.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
        threading.Thread(target=copy, args=(c, u), daemon=True).start()
        copy(u, c)
    s = socket.create_server(("0.0.0.0", 3129), backlog=200)
    while True:
        threading.Thread(target=handle, args=(s.accept()[0],), daemon=True).start()


def web(path, host, port):
    """Unix-Socket, der zu einem Webserver im Namespace führt."""
    s = socket.socket(socket.AF_UNIX)
    os.chdir(os.path.dirname(path) or ".")  # Socketpfade dürfen nur etwa 100 Zeichen haben
    s.bind(os.path.basename(path))
    s.listen(50)
    serve(s, lambda c: both(c, socket.create_connection((host, int(port)))))


def ntp(server):
    """Fragt einen Zeitserver und gibt Stratum und Abweichung aus."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.settimeout(3)
    s.connect((server, 123))
    s.send(b"\x23" + bytes(47))
    r = s.recv(100)
    print("stratum", r[1], "abweichung", round(struct.unpack(">I", r[40:44])[0] - 2208988800 - time.time()))


def dhcpv6():
    """Zustandslose DHCPv6-Anfrage, gibt angebotene Zeitserver (Option 56) aus."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.bind(("::", 546))
    s.settimeout(5)
    duid = b"\0\3\0\1" + os.urandom(6)
    msg = b"\x0babc" + struct.pack(">HH", 1, len(duid)) + duid + struct.pack(">HHHH", 6, 4, 56, 23) + struct.pack(">HHH", 8, 2, 0)
    s.sendto(msg, ("ff02::1:2", 547, 0, socket.if_nametoindex("eth0")))
    r, pos = s.recv(2000), 4
    while pos + 4 <= len(r):
        code, n = struct.unpack(">HH", r[pos:pos + 4])
        if code == 56:
            print(ipaddress.ip_address(r[pos + 8:pos + 24]))
        pos += 4 + n


def connect(server, target):
    """Versucht CONNECT über den Proxy einer Box und gibt die Statuszeile aus."""
    s = socket.create_connection((server, 9055), 5)
    s.sendall(f"CONNECT {target} HTTP/1.0\r\n\r\n".encode())
    print(s.recv(100).split(b"\r\n")[0].decode())


{"web": web, "transparent": transparent, "ntp": ntp, "dhcpv6": dhcpv6, "connect": connect, "proxy": connect_proxy, "forward": forward, "mdns": mdns, "query": query}[sys.argv[1]](*sys.argv[2:])
