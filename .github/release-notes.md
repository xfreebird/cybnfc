Native CybNFC builds for all three desktops.

- **macOS** — `CybNFC-*.dmg`, Apple-notarized, universal (Apple silicon + Intel), macOS 14 or later.
- **Linux** — `cybnfc-gnome-*-linux-*.tar.gz`, GTK4 / libadwaita. Unpack and run `./install.sh`.
  Needs GTK 4, libadwaita 1.x and hidapi at runtime (see the tarball's README).
- **Windows** — `CybNFC-*-x64-unsigned.msix`. **Unsigned: it cannot be installed as-is**, only
  inspected. The signed build (`CybNFC-*-x64.msix`), code-signed locally as eSemnBun, is uploaded
  to this release separately — install that one.

Authorised use only — this drives an RFID reader/copier.
