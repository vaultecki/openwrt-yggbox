#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
"""Erzeugt aus yggbox.toml, local.toml und einem Geräteprofil den Datei-Overlay."""
import ipaddress
import pathlib
import re
import shlex
import shutil
import sys
import tomllib

ROOT = pathlib.Path(__file__).resolve().parent
PACKAGES = [
    "-wpad-basic-mbedtls", "wpad-mesh-mbedtls",
    "yggdrasil", "luci-proto-yggdrasil", "luci", "luci-i18n-base-de",
    "tor", "ucode-mod-socket", "ucode-mod-uloop", "ucode-mod-ubus",
    "kmod-nft-bridge", "iw", "iperf3", "tcpdump-mini",
]


def merge(base, extra, path=""):
    for key, value in extra.items():
        if key not in base:  # Tippfehler sollen nicht unbemerkt bleiben
            sys.exit(f"local.toml: unbekannte Einstellung {path}{key}")
        if isinstance(value, dict) and isinstance(base.get(key), dict):
            merge(base[key], value, f"{path}{key}.")
        else:
            base[key] = value
    return base


def load(name):
    with open(ROOT / name, "rb") as f:
        return tomllib.load(f)


def check(cfg):
    def need(ok, msg):
        if not ok:
            sys.exit(f"Konfiguration: {msg}")

    name, radio = cfg["name"], cfg["radio"]
    for key in ("ssid", "mesh_id"):
        need(1 <= len(name[key].encode()) <= 32 and name[key].isprintable(),
             f"name.{key} muss 1 bis 32 Byte lang sein")
    need(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9-]{0,40}", name["hostname"]), "name.hostname ist ungültig")
    need(re.fullmatch(r"[A-Z]{2}", radio["country"]), "radio.country braucht zwei Großbuchstaben")
    need(1 <= radio["2g"]["channel"] <= 13, "radio.2g.channel muss 1 bis 13 sein")
    need(radio["2g"]["width"] in (20, 40), "radio.2g.width muss 20 oder 40 sein")
    need(36 <= radio["5g"]["channel"] <= 177, "radio.5g.channel ist kein 5-GHz-Kanal")
    need(radio["5g"]["width"] in (20, 40, 80, 160), "radio.5g.width ist ungültig")
    for band in ("2g", "5g"):
        need(0 <= radio[band]["priority"] <= 254, f"radio.{band}.priority muss 0 bis 254 sein")
    need(ipaddress.IPv6Address(cfg["admin"]["address"]) in ipaddress.ip_network("fd00::/8"),
         "admin.address muss in fd00::/8 liegen")
    for peer in cfg["yggdrasil"]["peers"]:
        need(re.fullmatch(r"(tcp|tls|quic|ws|wss)://[^\s'\"]+", peer), f"ungültiger Peer {peer}")


def main():
    device_name, out = sys.argv[1], pathlib.Path(sys.argv[2])
    cfg = load("yggbox.toml")
    if (ROOT / "local.toml").exists():
        merge(cfg, load("local.toml"))
    check(cfg)
    dev = load(f"devices/{device_name}.toml")

    overlay = out / "files"
    shutil.rmtree(overlay, ignore_errors=True)
    shutil.copytree(ROOT / "files", overlay)

    radio = cfg["radio"]
    env = {
        "SSID": cfg["name"]["ssid"],
        "MESH_ID": cfg["name"]["mesh_id"],
        "HOSTNAME": cfg["name"]["hostname"],
        "COUNTRY": radio["country"],
        "CHANNEL_5G": radio["5g"]["channel"], "WIDTH_5G": radio["5g"]["width"], "PRIO_5G": radio["5g"]["priority"],
        "CHANNEL_2G": radio["2g"]["channel"], "WIDTH_2G": radio["2g"]["width"], "PRIO_2G": radio["2g"]["priority"],
        "ADMIN_ADDRESS": cfg["admin"]["address"],
        "SINGLE_PORT": dev.get("single_port", ""),
        "PEERS": " ".join(cfg["yggdrasil"]["peers"]),
        "PUBLIC_PEERS": int(cfg["yggdrasil"]["public_peers"]),
        "SHARE_TOR": int(cfg["tor"]["share"]),
        "TEST_IPERF": int(cfg["test"]["iperf"]),
    }
    (overlay / "etc/yggbox/build.conf").write_text(
        "".join(f"{k}={shlex.quote(str(v))}\n" for k, v in env.items()))

    nft = overlay / "etc/yggbox/tor.nft"
    nft.write_text(nft.read_text().replace("@ADMIN_ADDRESS@", cfg["admin"]["address"]))

    if cfg["admin"]["ssh_keys"]:
        keys = overlay / "etc/dropbear/authorized_keys"
        keys.parent.mkdir(mode=0o700, parents=True)
        keys.write_text("\n".join(cfg["admin"]["ssh_keys"]) + "\n")
        keys.chmod(0o600)

    version, target = cfg["openwrt"]["version"], dev["target"]
    build = {
        "VERSION": version, "TARGET": target, "PROFILE": dev["profile"],
        "SHA256": cfg["openwrt"]["sha256"][target],
        "IB": f"openwrt-imagebuilder-{version}-{target.replace('/', '-')}.Linux-x86_64",
        "PACKAGES": " ".join(PACKAGES + dev.get("packages", [])),
    }
    (out / "build.env").write_text("".join(f"{k}={shlex.quote(v)}\n" for k, v in build.items()))


main()
