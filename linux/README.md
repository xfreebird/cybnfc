# CybNFC for GNOME (Linux)

A native GTK4 + libadwaita front end for the Camelote / CYB **NFC-X** USB reader (USB `0483:4343`),
built on the shared Swift `CybNFCKit` core from the repository root. It mirrors the macOS app:
tag detection, door-fob cloning, NFC-sticker cloning, a sticker editor, MIFARE Classic tools, key
recovery, 125 kHz read/clone, a device panel and a raw command console.

## Build dependencies

A Swift toolchain (6.x), GTK 4, libadwaita 1.x and hidapi:

```bash
# Fedora
sudo dnf install swift-lang gtk4-devel libadwaita-devel hidapi-devel pkgconf-pkg-config
# Debian / Ubuntu
sudo apt install libgtk-4-dev libadwaita-1-dev libhidapi-dev pkg-config
```

The HID transport uses hidapi's **hidraw** backend (`hidapi-hidraw`). Swift is installed from
swift.org or your distro.

## Build & run

```bash
cd linux
swift run cybnfc-gnome          # debug
swift build -c release          # release binary in .build/release/cybnfc-gnome
```

## Reader access (no root)

The reader is a vendor HID device. Install the udev rule so your desktop session can open it:

```bash
sudo cp packaging/70-cybnfc.rules /etc/udev/rules.d/
sudo udevadm control --reload && sudo udevadm trigger
# then replug the reader
```

## Install

```bash
PREFIX=/usr/local linux/packaging/install.sh
```

Installs the binary, the `.desktop` entry, the AppStream metainfo, the hicolor icon and the udev rule.

## Packages (.deb / .rpm) and tarball

Each release ships a `.deb` (Debian/Ubuntu), a `.rpm` (Fedora/RHEL) and a portable tarball. The
binary links the Swift runtime statically (`--static-swift-stdlib`); only GTK 4, libadwaita 1.x and
hidapi are needed at runtime, and the `.deb`/`.rpm` declare them so the package manager pulls them in.

```bash
# .deb + .rpm (needs nfpm on PATH — https://nfpm.goreleaser.com)
VERSION=1.0.0 linux/packaging/make-packages.sh
# -> dist/cybnfc_<version>_<arch>.deb  and  dist/cybnfc-<version>-1.<arch>.rpm

# Portable tarball (no nfpm; FHS tree + its own install.sh)
VERSION=1.0.0 linux/packaging/make-tarball.sh
# -> dist/cybnfc-gnome-<version>-linux-<arch>.tar.gz  (+ .sha256)
```

Install:

```bash
sudo apt install ./cybnfc_<version>_amd64.deb      # Debian/Ubuntu
sudo dnf install ./cybnfc-<version>-1.x86_64.rpm   # Fedora/RHEL
# or: tar xzf cybnfc-gnome-*.tar.gz && cd cybnfc-gnome-* && ./install.sh
```

The package config is `linux/packaging/nfpm.yaml`; `postinstall.sh` reloads the udev rule and refreshes
the icon/desktop caches. `.github/workflows/release.yml` builds all of these in the `swift:6.4-noble`
container (Ubuntu 24.04) and attaches them to the GitHub Release; `ci.yml` builds them on every PR.

## Notes

- The core (`CybNFCKit`) is shared with the macOS app. On Linux it uses hidapi; on macOS it uses
  IOKit. Only the GUI differs per platform (this GTK app; WinUI on Windows).
- The guided door-fob and sticker clone flows reimplement the macOS orchestration on the same Kit
  primitives (`scanDoorFob` / `writeDoorFob`, `readType2Sticker` / `writeType2Sticker`).
- **Authorised use only.** This drives an RFID copier, including key-recovery attacks and 125 kHz
  cloning. Use it only on tags and access-control systems you own or are authorised to test.
