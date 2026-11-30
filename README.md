# CybNFC

CybNFC is a native macOS app for the NFC-X USB reader. It detects 125 kHz and 13.56 MHz NFC-A responses, compares two tags, and reads and writes public NDEF records on NTAG213, NTAG215, and NTAG216 stickers. It requires macOS 14 or later.

## Use a tag

- **Tag detection** checks both frequencies with one scan. Choose **Compare another tag** to retain the first reading while scanning the second.
- **Clone NFC sticker** reads text or link records from a source sticker. Swap in a destination, inspect its existing content, then choose **Clone and verify**. Replacing existing content requires confirmation.
- **Write a sticker** lets you compose text, a link, or Wi-Fi settings. Inspect the destination before writing. CybNFC reads the sticker back to verify the result.
- **Door access** checks fob presence or a public identifier. The building administrator enrolls new fobs in the door system.

## Build locally

Run `swift test` for the hardware-independent test suites. Run `./make-app.sh` with Xcode installed to build a universal app for Apple silicon and Intel at `dist/CybNFC.app`.

## Create a notarized DMG

In GitHub Actions, open **Notarized macOS DMG** and select **Run workflow**. A version tag such as `v1.2.0` also starts a build. After tests pass, the workflow signs the app with Developer ID and hardened runtime, signs the disk image, submits it to Apple, staples the ticket and checks the image and mounted app with Gatekeeper.

Download the DMG from the completed run’s artifacts. Artifacts are kept for 30 days. A manual build takes its version from `Assets/Info.plist`. A version tag supplies the tagged version.

The distribution bundle identifier is `io.github.xfreebird.cybnfc`. The signing step uses the repository secrets `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_P8`. The last value is the multiline PEM key used by App Store Connect.
