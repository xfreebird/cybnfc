Native CybNFC builds for all three desktops.

- **macOS** — `CybNFC-*.dmg`, Apple-notarized, universal (Apple silicon + Intel), macOS 14 or later.
- **Linux** — GTK4 / libadwaita. Install `cybnfc_*_amd64.deb` (Debian/Ubuntu) or `cybnfc-*.x86_64.rpm`
  (Fedora/RHEL), which pull the GTK/hidapi runtime automatically. Or use the portable
  `cybnfc-gnome-*-linux-*.tar.gz` (unpack, run `./install.sh`; needs GTK 4, libadwaita 1.x and hidapi).
- **Windows** — `CybNFC-*-x64-unsigned.msix`. **Unsigned: it cannot be installed as-is**, only
  inspected. The signed build (`CybNFC-*-x64.msix`), code-signed locally as eSemnBun, is uploaded
  to this release separately — install that one.

Authorised use only — this drives an RFID reader/copier.
