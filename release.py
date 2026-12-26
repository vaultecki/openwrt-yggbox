#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
"""Signed releases.

  ./release.py key                create the key pair, once
  ./release.py build              build and sign all images, into build/release/<version>/
  ./release.py sign FOLDER VERSION DEVICE=FILE…   only write and sign the list

The private key is stored outside the repository, see KEY or YGGBOX_KEY.
"""
import datetime
import glob
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys

from render import ROOT, load, settings

KEY = pathlib.Path(os.environ.get("YGGBOX_KEY", "~/.config/yggbox/release.key")).expanduser()


def usign(*args):
    tools = glob.glob(str(ROOT / "build/work/*/openwrt-imagebuilder-*/staging_dir/host/bin/usign"))
    if not tools:
        sys.exit("usign is missing, it comes with the ImageBuilder. Run ./build.sh once first.")
    return subprocess.run([tools[0], *map(str, args)], capture_output=True, text=True)


def key():
    pub = KEY.with_suffix(".pub")
    if KEY.exists() or pub.exists():
        sys.exit(f"{KEY} already exists and will not be overwritten")
    KEY.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    old = os.umask(0o077)
    r = usign("-G", "-c", "yggbox release", "-s", KEY, "-p", pub)
    os.umask(old)
    if r.returncode or not KEY.exists():
        sys.exit(f"usign: {r.stderr}")
    print(f"Private key: {KEY}\n"
          "Keep it safe and make a copy: whoever has it can take over every box that trusts it.\n"
          "If it is lost, these boxes get no more updates.\n\n"
          "Add this to yggbox.toml or local.toml under [update]:\n"
          f'keys = ["{pub.read_text().splitlines()[1]}"]')


def sign(folder, version, images, keys=None):
    listing = {"product": "yggbox", "version": version,
               "date": datetime.datetime.now(datetime.timezone.utc).date().isoformat(), "images": {}}
    for device, name in images.items():
        data = (folder / name).read_bytes()
        listing["images"][device] = {"file": name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
    path, sig = folder / "release.json", folder / "release.json.sig"
    path.write_text(json.dumps(listing, indent=1) + "\n")
    r = usign("-S", "-m", path, "-s", KEY, "-x", sig)
    if r.returncode or not sig.exists():
        sys.exit(f"Signing failed: {r.stderr}")
    if keys is None:
        return
    check = folder / ".key"  # otherwise a wrong key would only show up on the boxes
    ok = False
    for k in keys:
        check.write_text(f"untrusted comment: yggbox\n{k}\n")
        ok = ok or usign("-V", "-q", "-m", path, "-x", sig, "-p", check).returncode == 0
    check.unlink(missing_ok=True)
    if not ok:
        sys.exit("The images do not trust this key: update.keys does not match " + str(KEY))


def build():
    cfg, _ = settings(release=True)
    if not KEY.exists():
        sys.exit("No key found, run ./release.py key first")
    if not cfg["update"]["url"] or not cfg["update"]["keys"]:
        sys.exit("update.url and update.keys must be set, otherwise the boxes cannot find the next update")
    if cfg["test"]["iperf"]:
        sys.exit("test.iperf opens a test port to the whole Ygg network. Switch it off in yggbox.toml for releases.")
    if subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, text=True).stdout:
        sys.exit("There are uncommitted changes. Only what is in the repository gets released.")
    version = cfg["version"]
    out = ROOT / "build/release" / version
    if out.exists():
        sys.exit(f"{out} already exists. Set a new version in yggbox.toml or remove the folder.")
    devices = [p.stem for p in sorted((ROOT / "devices").glob("*.toml")) if not load(f"devices/{p.name}").get("test_only")]
    subprocess.run([ROOT / "build.sh", *devices], check=True, env={**os.environ, "YGGBOX_RELEASE": "1"})
    out.mkdir(parents=True)
    images = {}
    for d in devices:
        for src in (ROOT / "build/images" / d).glob("*.bin"):
            kind = "sysupgrade" if src.name.endswith("-sysupgrade.bin") else src.stem.rsplit("-", 1)[1]
            name = f"yggbox-{version}-{d}-{kind}.bin"
            shutil.copy2(src, out / name)
            if kind == "sysupgrade":
                images[d] = name
        if d not in images:
            sys.exit(f"No sysupgrade image for {d}")
    sign(out, version, images, cfg["update"]["keys"])
    # Boxes only see stable releases. 0.0.x is for testing and must not reach them by itself.
    pre = " --prerelease" if version.startswith("0.0.") else ""
    print(f"\nDone: {out}\nTo publish it, for example on GitHub:\n"
          f"  git tag v{version} && git push origin v{version}\n"
          f"  gh release create v{version} {out.relative_to(ROOT)}/* --title 'yggbox {version}'{pre}")


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["key"]:
            key()
        case ["build"]:
            build()
        case ["sign", folder, version, *images]:
            sign(pathlib.Path(folder), version, dict(i.split("=", 1) for i in images))
        case _:
            sys.exit(__doc__)
