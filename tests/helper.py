#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
"""Small counterparts for the tests: proxy to the internet, mDNS device, DNS and NTP queries."""
import ipaddress
import json
import os
import random
import re
import select
import socket
import struct
import subprocess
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
    """CONNECT proxy on a Unix socket, runs outside the namespaces."""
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
            conn.sendall(b"HTTP/1.0 502 Error\r\n\r\n")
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
    """Forwards a TCP port in the test WAN to the Unix socket."""
    def handle(conn):
        out = socket.socket(socket.AF_UNIX)
        out.connect(path)
        both(conn, out)

    serve(socket.create_server((addr, int(port)), backlog=128), handle)


def encode(name):
    return b"".join(bytes([len(x)]) + x.encode() for x in name.split(".")) + b"\0"


def mdns(name, *addrs):
    """Answers mDNS queries for name.local, like Avahi or Bonjour."""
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
    """Prints 'rcode address ...'."""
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
    print("no reply")


def flood(server, name, count, *sources):
    """Sends DNS queries in one go, alternating between the source addresses. Prints the number of replies."""
    socks = []
    for a in sources or ("::",):
        s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        s.bind((a, 0))
        s.connect((server, 53))
        s.settimeout(1)
        socks.append(s)
    q = struct.pack(">HHHHHH", 1, 256, 1, 0, 0, 0) + encode(name) + struct.pack(">HH", 28, 1)
    for i in range(int(count)):
        socks[i % len(socks)].send(q)
    n = 0
    for s in socks:
        try:
            while s.recv(2000):
                n += 1
        except OSError:
            pass
    print(n)


def hold(server, count, *sources):
    """Opens connections to the proxy of a box. Prints how many of them it keeps."""
    socks = [socket.create_connection((server, 9055), 5, (sources[i % len(sources)], 0)) for i in range(int(count))]
    time.sleep(2)
    n = 0
    for s in socks:
        s.setblocking(False)
        try:
            s.recv(1)
        except BlockingIOError:
            n += 1
        except OSError:
            pass
    print(n)


def count(port, seconds):
    """Counts UDP packets and new TCP connections that arrive on a port."""
    u = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    u.bind(("::", int(port)))
    t = socket.create_server(("::", int(port)), family=socket.AF_INET6, backlog=100)
    end, n = time.time() + float(seconds), 0
    while time.time() < end:
        for s in select.select([u, t], [], [], 0.2)[0]:
            if s is u:
                s.recv(100)
            else:
                s.accept()[0].close()
            n += 1
    print(n)


def refused(host):
    """Does UDP to this address fail at once?"""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.settimeout(2)
    s.connect((host, 7777))
    s.send(b"x")
    try:
        s.recv(100)
    except TimeoutError:
        print("no answer")
    except OSError:
        print("refused")


def spray(seconds, port, *targets):
    """Tries to reach the targets directly, by UDP and TCP, about 500 times per second."""
    end = time.time() + float(seconds)
    socks = {a: socket.socket(socket.AF_INET6 if ":" in a else socket.AF_INET, socket.SOCK_DGRAM) for a in targets}
    while time.time() < end:
        for a, s in socks.items():
            try:
                s.sendto(b"leak", (a, int(port)))
            except OSError:
                pass
            c = socket.socket(s.family, socket.SOCK_STREAM)
            c.setblocking(False)
            c.connect_ex((a, int(port)))
            c.close()
        time.sleep(0.002)


def console(serial, listen, log):
    """Drives the serial console of a virtual machine. Runs one command per connection to "listen"."""
    c = socket.socket(socket.AF_UNIX)
    while c.connect_ex(serial):
        time.sleep(0.1)
    srv = socket.socket(socket.AF_UNIX)
    srv.bind(listen)
    srv.listen(5)
    out = open(log, "wb", buffering=0)
    job, buf, n, end, tail, ready = None, b"", 0, 0, b"", False
    prompt, asked = False, 0
    while True:
        if prompt and time.time() - asked > 2:      # the first one can get lost
            c.sendall(b"\n")
            asked = time.time()
        for s in select.select([c] + ([srv] if ready and not job else []), [], [], 0.5)[0]:
            if s is c:
                data = c.recv(65536)
                if not data:
                    return
                out.write(data)
                buf += data
                # Not before the system is up, otherwise the input ends up in the boot menu
                tail = tail[-100:] + data
                if b"GRUB" in tail:
                    ready, tail = False, b""
                    if job:
                        job.close()
                        job = None
                elif b"activate this console" in tail:
                    tail, prompt = b"", True
                elif prompt and (b":~#" in tail or b":/#" in tail):
                    prompt = False
                    ready = True
            else:
                job = srv.accept()[0]
                n, buf, end = n + 1, b"", time.time() + 10
                cmd = job.recv(65536).decode().replace("\t", " ")     # tabs would start the completion
                # The markers are put together by the shell, so the echo of the input does not match
                c.sendall(f"\n(echo '<<''{n}'; {cmd}\n) 2>/dev/null; echo '>>''{n}'\n".encode())
        if job and "; reboot" in cmd:
            job.close()
            job, ready = None, False
        if job:
            a, b = buf.find(b"<<%d" % n), buf.find(b">>%d" % n)
            if b < 0 and time.time() > end:
                c.sendall(b"\x03")      # whatever hangs must not block the next command
            if b >= 0 or time.time() > end:
                try:
                    if b >= 0:
                        job.sendall(buf[a + len(b"<<%d" % n):b].replace(b"\r", b"").strip() + b"\n")
                except OSError:
                    pass
                job.close()
                job = None


def sh(path, cmd):
    s = socket.socket(socket.AF_UNIX)
    s.connect(path)
    s.sendall(cmd.encode())
    try:
        while data := s.recv(65536):
            sys.stdout.write(data.decode(errors="replace"))
    except ConnectionResetError:
        pass


def raw(kind, *args):
    """Sends a forged router advertisement or neighbour advertisement from eth0."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_ICMPV6)
    s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_HOPS, 255)
    mac = bytes.fromhex(open("/sys/class/net/eth0/address").read().strip().replace(":", ""))
    if kind == "ra":
        prefix = struct.pack(">BBBBIII", 3, 4, 64, 0xc0, 3600, 3600, 0) + ipaddress.ip_address(args[0]).packed
        msg = struct.pack(">BBHBBHII", 134, 0, 0, 64, 0, 1800, 0, 0) + prefix + b"\1\1" + mac
    else:
        msg = struct.pack(">BBHI", 136, 0, 0, 0x20000000) + ipaddress.ip_address(args[0]).packed + b"\2\1" + mac
    for _ in range(3):
        s.sendto(msg, ("ff02::1", 0, 0, socket.if_nametoindex("eth0")))
        time.sleep(0.2)


def transparent(path):
    """Accepts connections redirected by nft and passes them on through connect_proxy."""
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


def redirect(port, target, hits):
    """Web server that sends everybody elsewhere and notes who gets there."""
    def handle(conn):
        path = conn.recv(4096).split(b" ")[1].decode()
        if path.startswith("/elsewhere"):
            print(path, file=open(hits, "a"))
            conn.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: 2\r\n\r\n{}")
        else:
            conn.sendall(f"HTTP/1.0 302 Found\r\nLocation: {target}{path}\r\nContent-Length: 0\r\n\r\n".encode())
        conn.close()

    serve(socket.create_server(("::", int(port)), family=socket.AF_INET6), handle)


def web(path, host, port):
    """Unix socket that leads to a web server in the namespace."""
    s = socket.socket(socket.AF_UNIX)
    os.chdir(os.path.dirname(path) or ".")  # socket paths are limited to about 100 characters
    s.bind(os.path.basename(path))
    s.listen(50)
    serve(s, lambda c: both(c, socket.create_connection((host, int(port)))))


def ntp(server):
    """Asks a time server and prints stratum and offset."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.settimeout(3)
    s.connect((server, 123))
    s.send(b"\x23" + bytes(47))
    r = s.recv(100)
    print("stratum", r[1], "offset", round(struct.unpack(">I", r[40:44])[0] - 2208988800 - time.time()))


def ntpd(address, offset):
    """Time server whose clock is off by the given number of seconds."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.bind((address, 123))
    while True:
        q, peer = s.recvfrom(100)
        t = struct.pack(">Q", int((time.time() + int(offset) + 2208988800) * 2**32))
        try:
            s.sendto(b"\x24\x01\x06\xec" + bytes(8) + b"TEST" + t + q[40:48] + t + t, peer)
        except OSError:  # during boot, the box may ask from an address without a way back
            pass


def dhcpv6():
    """Stateless DHCPv6 request, prints the offered time servers (option 56)."""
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
    """Tries CONNECT through the proxy of a box and prints the status line."""
    s = socket.create_connection((server, 9055), 5)
    s.sendall(f"CONNECT {target} HTTP/1.0\r\n\r\n".encode())
    print(s.recv(100).split(b"\r\n")[0].decode())


def neighbour(mode_file):
    """A box in the mesh that answers questions about gateways. Mode: quiet, liar (always new invented
    gateways) or gateway (says it is one)."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.bind(("::", 9054))
    while True:
        data, peer = s.recvfrom(2000)
        mode = open(mode_file).read().strip()
        if b"ask" not in data or mode == "quiet":
            continue
        me = subprocess.run(["ip", "-6", "addr", "show", "dev", "ygg"], capture_output=True, text=True).stdout
        me = re.search(r"inet6 (2[0-9a-f:]+)/", me)[1]
        gates = [[me, 0, 0]]
        if mode == "liar":
            gates = [["200:" + ":".join("%x" % random.randrange(1, 65536) for _ in range(7)), 1, 0] for _ in range(8)]
        s.sendto(json.dumps({"yggbox": 1, "gates": gates}).encode(), peer)


def fake_tor(path, mode_file, log):
    """Control connection and DNS of Tor. Mode: fine, silent (sends, but nothing comes back) or
    frozen (accepts connections and does not answer any more). Names starting with "slow" get no answer."""
    start, out = time.time(), open(log, "a", buffering=1)

    def mode():
        return open(mode_file).read().strip()

    def dns():
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.bind(("127.0.0.1", 9053))
        while True:
            q, peer = s.recvfrom(2000)
            if not q[13:].startswith(b"slow"):
                s.sendto(q[:2] + b"\x81\x80" + q[4:], peer)

    def handle(conn):
        try:
            talk(conn)
        except OSError:
            pass

    def talk(conn):
        for line in conn.makefile(newline="\r\n"):
            line = line.strip()
            while mode() == "frozen":
                time.sleep(0.2)
            t = time.time() - start
            if line.startswith(("EXTENDCIRCUIT", "SETCONF")):
                print(int(t), line, file=out)
            reply = ""
            if "bootstrap" in line:
                reply = "250-status/bootstrap-phase=NOTICE BOOTSTRAP PROGRESS=100\r\n"
            elif "established" in line:
                reply = "250-status/circuit-established=1\r\n"
            elif "traffic" in line:
                n = int(t * 1000)
                reply = f"250-traffic/read={n if mode() == 'fine' else 5}\r\n250-traffic/written={n}\r\n"
            elif "orconn" in line:
                reply = "250+orconn-status=\r\n$A CONNECTED\r\n.\r\n"
            elif "valid-after" in line:
                reply = time.strftime("250-consensus/valid-after=%Y-%m-%d %H:00:00\r\n", time.gmtime())
            elif line.startswith("MAPADDRESS ::="):
                reply = f"250 [fd79:6762:746f::{random.randrange(1, 65536):x}]={line[14:]}\r\n"
                conn.sendall(reply.encode())
                continue
            conn.sendall((reply + "250 OK\r\n").encode())

    threading.Thread(target=dns, daemon=True).start()
    srv = socket.socket(socket.AF_UNIX)
    srv.bind(path)
    srv.listen(5)
    serve(srv, handle)


def names(server, prefix, count, pause=0):
    """Asks for many different names (or always the same one, if there is no %) without waiting for answers."""
    s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    s.connect((server, 53))
    for i in range(int(count)):
        name = prefix.replace("%", str(i))
        s.send(struct.pack(">HHHHHH", i & 65535, 256, 1, 0, 0, 0) + encode(name) + struct.pack(">HH", 28, 1))
        if float(pause):
            time.sleep(float(pause))


def many(server, prefix, count):
    """Asks for slow names, each from a new address. Prints how many are rejected at once."""
    socks = []
    for i in range(int(count)):
        a = f"{prefix}:bad::{i + 1:x}"
        subprocess.run(["ip", "addr", "add", a + "/64", "dev", "eth0", "nodad"])
        s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        s.bind((a, 0))
        s.connect((server, 53))
        s.send(struct.pack(">HHHHHH", i, 256, 1, 0, 0, 0) + encode(f"slow{i}x.example") + struct.pack(">HH", 28, 1))
        socks.append(s)
    time.sleep(2)
    print(len(select.select(socks, [], [], 0)[0]))


{"neighbour": neighbour, "fake_tor": fake_tor, "names": names, "many": many, "redirect": redirect, "console": console, "sh": sh, "count": count, "refused": refused, "spray": spray, "raw": raw, "flood": flood, "hold": hold, "web": web, "transparent": transparent, "ntp": ntp, "ntpd": ntpd, "dhcpv6": dhcpv6, "connect": connect, "proxy": connect_proxy, "forward": forward, "mdns": mdns, "query": query}[sys.argv[1]](*sys.argv[2:])
