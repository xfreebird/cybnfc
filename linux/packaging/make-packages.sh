#!/usr/bin/env bash
# Build CybNFC for GNOME (release) and produce .deb and .rpm into dist/ with nfpm.
# Usage: [VERSION=1.0.0] linux/packaging/make-packages.sh
# Requires nfpm on PATH (https://nfpm.goreleaser.com). The Swift runtime is linked
# statically; GTK 4, libadwaita and hidapi are declared as package dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."                     # linux/
repo_root="$(cd .. && pwd)"

case "$(uname -m)" in
    x86_64)        export NFPM_ARCH=amd64 ;;
    aarch64|arm64) export NFPM_ARCH=arm64 ;;
    *)             export NFPM_ARCH="$(uname -m)" ;;
esac

version="${VERSION:-}"
if [[ -z "$version" ]]; then
    version="$(/usr/bin/awk -F'[<>]' '/CFBundleShortVersionString/{getline; gsub(/[^0-9.]/,"",$3); print $3; exit}' "$repo_root/Assets/Info.plist" 2>/dev/null || true)"
    version="${version:-0.0.0}"
fi
export VERSION="$version"

command -v nfpm >/dev/null 2>&1 || { echo "nfpm not found on PATH (https://nfpm.goreleaser.com)" >&2; exit 1; }

echo "Building CybNFC for GNOME ${VERSION} (${NFPM_ARCH}, release, static Swift stdlib)…"
swift build -c release --static-swift-stdlib
test -x ".build/release/cybnfc-gnome"

mkdir -p "$repo_root/dist"
echo "Packaging .deb and .rpm…"
nfpm package -f packaging/nfpm.yaml -p deb -t "$repo_root/dist/"
nfpm package -f packaging/nfpm.yaml -p rpm -t "$repo_root/dist/"

echo "Done:"
ls -la "$repo_root/dist/"*.deb "$repo_root/dist/"*.rpm
