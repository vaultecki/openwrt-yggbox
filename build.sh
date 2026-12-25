#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ecki
# SPDX-License-Identifier: GPL-2.0-or-later
# Baut yggbox-Images:  ./build.sh [gerät ...]
# Ohne Angabe: alle echten Geräte aus devices/. Ergebnis: build/images/<gerät>/
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

devices=("$@")
if [ ${#devices[@]} -eq 0 ]; then
	for f in devices/*.toml; do
		grep -q '^test_only' "$f" || devices+=("$(basename "$f" .toml)")
	done
fi

fetch() { # Archiv laden und gegen die festgelegte Prüfsumme prüfen
	local file="build/dl/$IB.tar.zst"
	mkdir -p build/dl
	if [ ! -f "$file" ]; then
		echo "Lade $IB"
		curl -fL --no-progress-meter -o "$file.part" \
			"https://downloads.openwrt.org/releases/$VERSION/targets/$TARGET/$IB.tar.zst"
		mv "$file.part" "$file"
	fi
	echo "$SHA256  $file" | sha256sum --check --quiet
}

build() { # jedes Gerät hat seinen eigenen ImageBuilder, daher parallel möglich
	local work="build/work/$1" out="build/images/$1"
	. "$work/build.env"
	if [ ! -f "$work/$IB/.entpackt" ]; then
		tar --zstd -xf "build/dl/$IB.tar.zst" -C "$work" || return 1
		touch "$work/$IB/.entpackt"
	fi
	rm -rf "$out"
	mkdir -p "$out"
	env -u MAKEFLAGS make -C "$work/$IB" image PROFILE="$PROFILE" PACKAGES="$PACKAGES" \
		FILES="$PWD/$work/files" BIN_DIR="$PWD/$out" EXTRA_IMAGE_NAME=yggbox
}

for dev in "${devices[@]}"; do
	[ -f "devices/$dev.toml" ] || { echo "Unbekanntes Gerät: $dev" >&2; exit 1; }
	mkdir -p "build/work/$dev"
	python3 render.py "$dev" "build/work/$dev"
	. "build/work/$dev/build.env"
	fetch
done

pids=()
for dev in "${devices[@]}"; do
	build "$dev" >"build/work/$dev/build.log" 2>&1 &
	pids+=($!)
done
failed=0
for i in "${!devices[@]}"; do
	if wait "${pids[$i]}"; then
		echo "Fertig: build/images/${devices[$i]}/"
	else
		echo "FEHLER bei ${devices[$i]}, siehe build/work/${devices[$i]}/build.log" >&2
		failed=1
	fi
done
exit $failed
