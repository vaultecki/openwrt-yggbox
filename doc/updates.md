# Updates

> **Not yet tested on hardware.** Search, signature check, download and what survives an update are tested in a virtual box.
> Flashing itself is not. Try the first update on a box you can easily get to. See the [roadmap](roadmap.md).

Once a night each box looks for new images through Tor, even without its own internet connection. You install them with
a click on the yggbox page, or let the box do it by switching on automatic updates.

Automatic updates are spread over four days, so that a faulty image does not hit all boxes on the same day. There is no
automatic way back: if a box no longer starts after an update, someone has to go there.

The source and the keys are in `yggbox.toml` under `[update]`; put your own in `local.toml`. Without a key the box does
not search. Any web server with HTTPS works as a source, and so does one inside the Yggdrasil network
(`http://[201:...]/`), which the box contacts directly.

## How it works

[yggbox-update](../files/usr/sbin/yggbox-update) downloads `release.json` and its signature. The list names the
version and, for each device, the file, size and SHA-256 checksum. The box installs an image only if

1. the list is signed with one of the keys in its current image,
2. the version is newer than its own,
3. size and checksum match, and
4. `sysupgrade --test` accepts the image for this device.

## Publishing a release

```
./release.py key      # once: creates a key pair in ~/.config/yggbox/
./release.py build    # builds all devices from the committed state and signs them
```

`yggbox.toml` already contains the public key for the releases of this project. For your own releases, create a key and
put it and your own `url` into `local.toml` under `[update]`, ideally before flashing any box. Boxes without your key
have to be updated by hand once.

- Keep a copy of the private key in a safe place. Anyone who has it can take over every box that trusts it. If the only
  key is lost, every box has to be updated by hand.
- Set `iperf = false` under `[test]`. The build refuses to publish an open test port.

Raise `version` in `yggbox.toml` for every release. `./release.py build` then prints the commands for a GitHub
release. Boxes do not receive prereleases (`--prerelease`).
As long as there is no stable release, they report "Update source not reachable".

Versions are plain numbers, a suffix such as `-rc1` is not possible. Prereleases for testing are therefore called 0.0.x
and have to be installed by hand. 0.1.0 will be the first stable release. That way, test boxes recognise it as newer.

From `local.toml` a release build uses only `[update]`, so your SSH keys do not end up in the image.

**Changing the key:** first publish a version with both the old and the new key in `keys`, and remove the old one later.

## What survives an update

With settings kept, which is the default:

- the Yggdrasil key, and with it the box's address, its clients' network and its Meshname
- the settings on the yggbox page, the password, SSH keys and Tor's entry guards
- values from the `local.toml` the box was built with, such as your own mesh ID
- your own firewall rules, and Tor settings in `/etc/tor/torrc.d/`

yggbox's own firewall rules (named `ygb_*`) and its [torrc](../files/etc/yggbox/torrc) always come from the new image.
Changes to them are lost.

## Losing the Yggdrasil key

The key is lost with `sysupgrade -n`, when "Keep settings" is unticked, on a factory reset and on recovery through the
bootloader. The box then gets a new address, and nobody can reach it at the old one.

If you depend on the address, create a backup in LuCI. It contains the private key: keep it secret, and never restore
it on two boxes at the same time.
