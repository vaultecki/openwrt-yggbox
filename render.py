#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
"""Creates the file overlay from yggbox.toml, local.toml and a device profile."""
import base64
import ipaddress
import json
import os
import pathlib
import re
import shlex
import shutil
import struct
import sys
import tomllib

ROOT = pathlib.Path(__file__).resolve().parent
PACKAGES = [
    "-wpad-basic-mbedtls", "wpad-mesh-mbedtls",
    "yggdrasil", "luci-proto-yggdrasil", "luci", "luci-i18n-base-de",
    "tor", "ucode-mod-socket", "ucode-mod-uloop", "ucode-mod-ubus",
    "kmod-nft-bridge", "iw", "iperf3", "tcpdump-mini", "curl",
]
# Phones as internet connection (USB tethering). usbmuxd is for iPhones.
USB_PACKAGES = [
    "kmod-usb3", "kmod-usb-net-rndis", "kmod-usb-net-cdc-ether", "kmod-usb-net-cdc-ncm",
    "kmod-usb-net-ipheth", "usbmuxd",
]


def merge(base, extra, path=""):
    for key, value in extra.items():
        if key not in base:  # typos should not go unnoticed
            sys.exit(f"local.toml: unknown setting {path}{key}")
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
            sys.exit(f"Configuration: {msg}")

    name, radio = cfg["name"], cfg["radio"]
    for key in ("ssid", "mesh_id"):
        need(1 <= len(name[key].encode()) <= 32 and name[key].isprintable(),
             f"name.{key} must be 1 to 32 bytes long")
    need(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9-]{0,40}", name["hostname"]), "name.hostname is invalid")
    need(re.fullmatch(r"[A-Z]{2}", radio["country"]), "radio.country needs two capital letters")
    need(1 <= radio["2g"]["channel"] <= 13, "radio.2g.channel must be 1 to 13")
    need(radio["2g"]["width"] in (20, 40), "radio.2g.width must be 20 or 40")
    need(36 <= radio["5g"]["channel"] <= 177, "radio.5g.channel is not a 5 GHz channel")
    need(radio["5g"]["width"] in (20, 40, 80, 160), "radio.5g.width is invalid")
    for band in ("2g", "5g"):
        need(0 <= radio[band]["priority"] <= 254, f"radio.{band}.priority must be 0 to 254")
    need(ipaddress.IPv6Address(cfg["admin"]["address"]) in ipaddress.ip_network("fd00::/8"),
         "admin.address must be within fd00::/8")
    for peer in cfg["yggdrasil"]["peers"]:
        need(re.fullmatch(r"(tcp|tls|quic|ws|wss)://[^\s'\"]+", peer), f"invalid peer {peer}")

    update = cfg["update"]
    need(re.fullmatch(r"[0-9]{1,8}(\.[0-9]{1,8}){0,3}", cfg["version"]), "version must look like 1.2.3")
    need(not update["url"] or re.fullmatch(r"https://[^\s'\"]+|http://\[[23][0-9a-f]{2}:[0-9a-f:]+\][^\s'\"]*", update["url"]),
         "update.url must start with https:// or point to a Ygg address")
    for key in update["keys"]:
        try:
            raw = base64.b64decode(key, validate=True)
        except ValueError:
            raw = b""
        need(len(raw) == 42 and raw[:2] == b"Ed", f"invalid update key {key}")


def settings(release=False):
    """Settings with and without local.toml. For releases, only its [update] section counts."""
    base, cfg = load("yggbox.toml"), load("yggbox.toml")
    if (ROOT / "local.toml").exists():
        local = load("local.toml")
        merge(cfg, {k: v for k, v in local.items() if k == "update"} if release else local)
    check(cfg)
    return cfg, cfg if release else base


def environment(cfg):
    """Values the scripts on the box need and local.toml can change."""
    radio = cfg["radio"]
    return {
        "SSID": cfg["name"]["ssid"],
        "MESH_ID": cfg["name"]["mesh_id"],
        "HOSTNAME": cfg["name"]["hostname"],
        "COUNTRY": radio["country"],
        "CHANNEL_5G": radio["5g"]["channel"], "WIDTH_5G": radio["5g"]["width"], "PRIO_5G": radio["5g"]["priority"],
        "CHANNEL_2G": radio["2g"]["channel"], "WIDTH_2G": radio["2g"]["width"], "PRIO_2G": radio["2g"]["priority"],
        "ADMIN_ADDRESS": cfg["admin"]["address"],
        "PEERS": " ".join(cfg["yggdrasil"]["peers"]),
        "PUBLIC_PEERS": int(cfg["yggdrasil"]["public_peers"]),
        "SHARE_TOR": int(cfg["tor"]["share"]),
        "TEST_IPERF": int(cfg["test"]["iperf"]),
        "UPDATE_URL": cfg["update"]["url"].rstrip("/"),
        "UPDATE_KEYS": " ".join(cfg["update"]["keys"]),
        "AUTO_UPDATE": int(cfg["update"]["auto"]),
    }


def shell(env):
    return "".join(f"{k}={shlex.quote(str(v))}\n" for k, v in env.items())


def sfh(data):
    """SuperFastHash, by which LuCI looks up its texts. ASCII only."""
    def u16(i):
        return data[i] | data[i + 1] << 8

    n, m = len(data), 0xffffffff
    h, i = n, n & ~3
    for k in range(0, i, 4):
        h = (h + u16(k)) & m
        h = (h << 16 & m) ^ u16(k + 2) << 11 ^ h
        h = (h + (h >> 11)) & m
    if n & 3 == 3:
        h = (h + u16(i)) & m
        h ^= h << 16 & m
        h ^= data[i + 2] << 18
        h = (h + (h >> 11)) & m
    elif n & 3 == 2:
        h = (h + u16(i)) & m
        h ^= h << 11 & m
        h = (h + (h >> 17)) & m
    elif n & 3 == 1:
        h = (h + data[i]) & m
        h ^= h << 10 & m
        h = (h + (h >> 1)) & m
    for left, right in ((3, 5), (4, 17), (25, 6)):
        h ^= h << left & m
        h = (h + (h >> right)) & m
    return h


def translations():
    """Texts from po/, as {language: {English: translation}}."""
    out = {}
    for po in (ROOT / "po").glob("*.po"):
        entries = re.findall(r'^msgid (".+")\nmsgstr (".+")$', po.read_text(), re.M)
        out[po.stem] = {json.loads(a): json.loads(b) for a, b in entries}
    return out


def write_translations(folder):
    """The .lmo files LuCI reads. The ImageBuilder does not include LuCI's own converter."""
    folder = pathlib.Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    for lang, texts in translations().items():
        data, index = b"", []
        for english, text in texts.items():
            raw = text.encode()
            index.append((sfh(english.encode("ascii")), 1, len(data), len(raw)))
            data += raw + bytes(-len(raw) % 4)
        table = b"".join(struct.pack(">4I", *entry) for entry in sorted(index))
        (folder / f"yggbox.{lang}.lmo").write_bytes(data + table + struct.pack(">I", len(data)))


def main():
    device_name, out = sys.argv[1], pathlib.Path(sys.argv[2])
    release = os.environ.get("YGGBOX_RELEASE") == "1"
    cfg, base = settings(release)
    dev = load(f"devices/{device_name}.toml")

    overlay = out / "files"
    shutil.rmtree(overlay, ignore_errors=True)
    shutil.copytree(ROOT / "files", overlay)
    write_translations(overlay / "usr/lib/lua/luci/i18n")

    env, base_env = environment(cfg), environment(base)
    fixed = {"YGGBOX_VERSION": cfg["version"], "DEVICE": device_name, "SINGLE_PORT": dev.get("single_port", ""),
             "USB": int(dev.get("usb", False))}
    conf = overlay / "etc/yggbox"
    # The last line applies the differences that 90-yggbox took over from local.image
    (conf / "build.conf").write_text(
        shell(fixed | base_env) + "[ ! -f /etc/yggbox/local.conf ] || . /etc/yggbox/local.conf\n")
    if not release and (ROOT / "local.toml").exists():
        (conf / "local.image").write_text(shell({k: v for k, v in env.items() if v != base_env[k]}))

    if cfg["admin"]["ssh_keys"] and not release:
        keys = overlay / "etc/dropbear/authorized_keys"
        keys.parent.mkdir(mode=0o700, parents=True)
        keys.write_text("\n".join(cfg["admin"]["ssh_keys"]) + "\n")
        keys.chmod(0o600)

    version, target = cfg["openwrt"]["version"], dev["target"]
    build = {
        "VERSION": version, "TARGET": target, "PROFILE": dev["profile"],
        "SHA256": cfg["openwrt"]["sha256"][target],
        "IB": f"openwrt-imagebuilder-{version}-{target.replace('/', '-')}.Linux-x86_64",
        "PACKAGES": " ".join(PACKAGES + (USB_PACKAGES if dev.get("usb") else []) + dev.get("packages", [])),
    }
    (out / "build.env").write_text("".join(f"{k}={shlex.quote(v)}\n" for k, v in build.items()))


if __name__ == "__main__":
    main()
