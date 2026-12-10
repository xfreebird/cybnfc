#!/usr/bin/env bash
# Build CybNFC for GNOME (release) and stage a portable tarball into dist/.
# Usage: [VERSION=1.0.0] linux/packaging/make-tarball.sh
#
# The tarball holds an FHS tree (bin/, share/, lib/udev/) plus its own install.sh, so a user
# unpacks and runs ./install.sh [PREFIX]. The Swift runtime is linked statically
# (--static-swift-stdlib); GTK 4, libadwaita and hidapi stay dynamic and must be present at
# runtime (see the printed note and README).
set -euo pipefail
cd "$(dirname "$0")/.."                     # linux/
repo_root="$(cd .. && pwd)"

arch="$(uname -m)"
version="${VERSION:-}"
if [[ -z "$version" ]]; then
    # Fall back to the macOS app version so all three platforms share one number.
    version="$(/usr/bin/awk -F'[<>]' '/CFBundleShortVersionString/{getline; gsub(/[^0-9.]/,"",$3); print $3; exit}' "$repo_root/Assets/Info.plist" 2>/dev/null || true)"
    version="${version:-0.0.0}"
fi
name="cybnfc-gnome-${version}-linux-${arch}"
app_id="io.github.xfreebird.cybnfc"

echo "Building CybNFC for GNOME ${version} (${arch}, release, static Swift stdlib)…"
swift build -c release --static-swift-stdlib
bin="$(swift build -c release --show-bin-path)/cybnfc-gnome"
test -x "$bin"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
root="$stage/$name"
install -Dm755 "$bin"                                   "$root/bin/cybnfc-gnome"
install -Dm644 "data/$app_id.desktop"                   "$root/share/applications/$app_id.desktop"
install -Dm644 "data/$app_id.metainfo.xml"              "$root/share/metainfo/$app_id.metainfo.xml"
install -Dm644 "data/$app_id.png"                       "$root/share/icons/hicolor/256x256/apps/$app_id.png"
install -Dm644 "data/$app_id-128.png"                   "$root/share/icons/hicolor/128x128/apps/$app_id.png"
install -Dm644 "packaging/70-cybnfc.rules"              "$root/lib/udev/rules.d/70-cybnfc.rules"
[[ -f "$repo_root/LICENSE" ]] && install -Dm644 "$repo_root/LICENSE" "$root/LICENSE" || true

cat > "$root/install.sh" <<'INSTALL'
#!/usr/bin/env bash
# Install the prebuilt CybNFC for GNOME. Usage: ./install.sh [PREFIX]   (default /usr/local)
set -euo pipefail
cd "$(dirname "$0")"
PREFIX="${1:-${PREFIX:-/usr/local}}"
SUDO=""; [[ -w "$PREFIX" ]] || SUDO="sudo"
echo "Installing CybNFC to $PREFIX (may prompt for sudo)…"
$SUDO cp -a bin/.   "$PREFIX/bin/"
$SUDO cp -a share/. "$PREFIX/share/"
echo "Installing the udev rule for the reader (0483:4343)…"
$SUDO install -Dm644 lib/udev/rules.d/70-cybnfc.rules /etc/udev/rules.d/70-cybnfc.rules
$SUDO udevadm control --reload && $SUDO udevadm trigger || true
command -v gtk-update-icon-cache >/dev/null && $SUDO gtk-update-icon-cache -qtf "$PREFIX/share/icons/hicolor" || true
echo "Done. Launch 'CybNFC' from your app grid, or run cybnfc-gnome. Replug the reader so the rule applies."
echo "Runtime dependencies: GTK 4, libadwaita 1.x, hidapi (hidraw). Fedora: gtk4 libadwaita hidapi; Debian/Ubuntu: libgtk-4-1 libadwaita-1-0 libhidapi-hidraw0."
INSTALL
chmod +x "$root/install.sh"

cat > "$root/README.txt" <<README
CybNFC for GNOME ${version} (${arch})

Install:   ./install.sh [PREFIX]      (default /usr/local; uses sudo if needed)
Run:       cybnfc-gnome               (or launch "CybNFC" from the app grid)

Runtime dependencies (not bundled): GTK 4, libadwaita 1.x, hidapi (hidraw backend).
  Fedora:        sudo dnf install gtk4 libadwaita hidapi
  Debian/Ubuntu: sudo apt install libgtk-4-1 libadwaita-1-0 libhidapi-hidraw0

The reader is USB 0483:4343; install.sh adds a udev rule so your desktop session can open it
without root. Authorised use only. See https://github.com/xfreebird/cybnfc
README

mkdir -p "$repo_root/dist"
tarball="$repo_root/dist/$name.tar.gz"
tar -C "$stage" -czf "$tarball" "$name"
( cd "$repo_root/dist" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256" 2>/dev/null || shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256" )
echo "Done: $tarball"
ls -la "$tarball"
