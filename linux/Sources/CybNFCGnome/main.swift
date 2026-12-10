import CAdwaita
import Foundation

// CybNFC for GNOME — native GTK4/libadwaita front end for the Camelote / CYB "NFC-X" USB reader,
// on the shared Swift CybNFCKit core. See linux/README.md.
let application = CybNFCApplication()
exit(application.run(CommandLine.arguments))
