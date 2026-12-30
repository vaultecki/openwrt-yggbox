# Building

> **Hardware tests have only just begun.** So far, only the image for the GL-MT3000 has been booted on a router. See the [roadmap](roadmap.md).

```
./build.sh                    # all devices in devices/
./build.sh glinet_gl-mt3000   # just one
./build.sh test-x86           # test system for the test suites
```

`build.sh` downloads the official OpenWrt ImageBuilder, checks it against the checksum in `yggbox.toml` and builds all
devices in parallel. The images end up in `build/images/<device>/`, the log in `build/work/<device>/build.log`. The
`build/` directory takes up several gigabytes.

It needs Linux on x86-64, Python 3.11 or newer, `curl`, `tar` with zstd, and the
[ImageBuilder's requirements](https://openwrt.org/docs/guide-user/additional-software/imagebuilder).

## Settings

[yggbox.toml](../yggbox.toml) holds the defaults. Put your own values in a `local.toml`, which is not committed:

```
cp local.toml.example local.toml
```

It overrides single values. Unknown settings stop the build, so typos do not go unnoticed. Mesh ID and channels must be
the same across the whole network. Changing them cuts the box off from everyone who does not follow.

- One image per device type, the same for every operator. The Yggdrasil key is created on first boot and is never part
  of the image.
- The standard image contains no secrets and may be published. An image built with your SSH keys in `local.toml` should
  not be passed on.
- For published images, see [updates](updates.md#publishing-a-release).

## Repository layout

| Path | Contents |
|---|---|
| `yggbox.toml` | settings: names, channels, peers, update source |
| `local.toml.example` | template for your own `local.toml` |
| `devices/` | one profile per device: target, profile name, special cases |
| `files/` | files for the image: firewall, first-boot setup, services, LuCI page |
| `po/` | translations of the LuCI page, one file per language |
| `render.py` | checks the settings, fills in `files/` and converts the translations |
| `build.sh` | fetches the ImageBuilder and builds |
| `release.py` | builds and signs [releases](updates.md#publishing-a-release) |
| `tests/` | [test suites](testing.md) |
| `doc/` | this documentation |

On first boot, and again after every update,
[90-yggbox](../files/etc/uci-defaults/90-yggbox) sets up the network and
[91-yggbox-wlan](../files/etc/uci-defaults/91-yggbox-wlan) the Wi-Fi.

## Translating the page

The page is written in English. `po/<language>.po` holds the translations, one `msgid` and one `msgstr` line per text.
For a new language, copy `po/de.po`, translate it and add `luci-i18n-base-<language>` to `PACKAGES` in `render.py`.
`tests/luci.sh` reports missing and unused texts. Update messages come from
[yggbox-update](../files/usr/sbin/yggbox-update) and are translated the same way.

## Adding a device

1. Check the [requirements](hardware.md#requirements).
2. Create `devices/<name>.toml` with `target` and `profile`. If the device has only one network port, add
   `single_port`. With a USB port, `usb = true` adds support for phones as internet connection. If the target is new,
   add the ImageBuilder's checksum to `yggbox.toml`.
3. Build, flash and work through the steps in [hardware](hardware.md#adding-a-device).
