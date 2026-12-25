#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
"""Signierte Veröffentlichungen.

  ./release.py key                Schlüsselpaar anlegen, einmalig
  ./release.py build              alle Images bauen und signieren, nach build/release/<version>/
  ./release.py sign ORDNER VERSION GERÄT=DATEI…   nur Liste schreiben und signieren

Der private Schlüssel liegt außerhalb des Repos, siehe KEY oder YGGBOX_KEY.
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
        sys.exit("usign fehlt, es kommt mit dem ImageBuilder. Erst einmal ./build.sh ausführen.")
    return subprocess.run([tools[0], *map(str, args)], capture_output=True, text=True)


def key():
    pub = KEY.with_suffix(".pub")
    if KEY.exists() or pub.exists():
        sys.exit(f"{KEY} gibt es schon und wird nicht überschrieben")
    KEY.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    old = os.umask(0o077)
    r = usign("-G", "-c", "yggbox release", "-s", KEY, "-p", pub)
    os.umask(old)
    if r.returncode or not KEY.exists():
        sys.exit(f"usign: {r.stderr}")
    print(f"Privater Schlüssel: {KEY}\n"
          "Sicher aufbewahren und eine Kopie anlegen: Wer ihn hat, kann jede Box übernehmen, die ihm\n"
          "vertraut. Geht er verloren, bekommen diese Boxen keine Updates mehr.\n\n"
          "In yggbox.toml oder local.toml unter [update] eintragen:\n"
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
        sys.exit(f"Signieren fehlgeschlagen: {r.stderr}")
    if keys is None:
        return
    check = folder / ".key"  # Sonst merkt man erst auf den Boxen, dass der Schlüssel nicht passt
    ok = False
    for k in keys:
        check.write_text(f"untrusted comment: yggbox\n{k}\n")
        ok = ok or usign("-V", "-q", "-m", path, "-x", sig, "-p", check).returncode == 0
    check.unlink(missing_ok=True)
    if not ok:
        sys.exit("Die Images vertrauen diesem Schlüssel nicht: update.keys passt nicht zu " + str(KEY))


def build():
    cfg, _ = settings(release=True)
    if not KEY.exists():
        sys.exit("Kein Schlüssel vorhanden, erst ./release.py key ausführen")
    if not cfg["update"]["url"] or not cfg["update"]["keys"]:
        sys.exit("update.url und update.keys müssen gesetzt sein, sonst finden die Boxen das nächste Update nicht")
    if cfg["test"]["iperf"]:
        sys.exit("test.iperf öffnet einen Testport für das ganze Ygg-Netz. Für Veröffentlichungen in yggbox.toml abschalten.")
    if subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, text=True).stdout:
        sys.exit("Es gibt nicht eingecheckte Änderungen. Veröffentlicht wird nur, was im Repo steht.")
    version = cfg["version"]
    out = ROOT / "build/release" / version
    if out.exists():
        sys.exit(f"{out} gibt es schon. Neue Version in yggbox.toml eintragen oder den Ordner entfernen.")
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
            sys.exit(f"Kein sysupgrade-Image für {d}")
    sign(out, version, images, cfg["update"]["keys"])
    print(f"\nFertig: {out}\nVeröffentlichen, zum Beispiel auf GitHub:\n"
          f"  git tag v{version} && git push origin v{version}\n"
          f"  gh release create v{version} {out.relative_to(ROOT)}/* --title 'yggbox {version}'")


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
