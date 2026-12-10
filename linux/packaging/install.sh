#!/usr/bin/env bash
# Build and install CybNFC for GNOME. Usage: [PREFIX=/usr] linux/packaging/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

PREFIX="${PREFIX:-/usr/local}"
SUDO=""
[[ -w "$PREFIX" ]] || SUDO="sudo"

echo "Building (release)…"
swift build -c release
bin="$(swift build -c release --show-bin-path)/cybnfc-gnome"
test -x "$bin"

echo "Installing to $PREFIX (may prompt for sudo)…"
$SUDO install -Dm755 "$bin" "$PREFIX/bin/cybnfc-gnome"
$SUDO install -Dm644 data/io.github.xfreebird.cybnfc.desktop "$PREFIX/share/applications/io.github.xfreebird.cybnfc.desktop"
$SUDO install -Dm644 data/io.github.xfreebird.cybnfc.metainfo.xml "$PREFIX/share/metainfo/io.github.xfreebird.cybnfc.metainfo.xml"

echo "Installing the udev rule for the reader (0483:4343)…"
$SUDO install -Dm644 packaging/70-cybnfc.rules /etc/udev/rules.d/70-cybnfc.rules
$SUDO udevadm control --reload && $SUDO udevadm trigger || true

echo "Done. Launch 'CybNFC' from your app grid, or run cybnfc-gnome. Replug the reader so the udev rule applies."
