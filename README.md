# CybNFC

CybNFC is a native macOS app for the NFC-X USB reader. It detects 125 kHz and 13.56 MHz NFC-A responses, compares two tags, and reads and writes public NDEF records on NTAG213, NTAG215, and NTAG216 stickers. It requires macOS 14 or later.

[Download the latest notarized DMG from GitHub Releases](https://github.com/xfreebird/cybnfc/releases/latest)

## Screenshots

The native macOS app is shown with simulated stickers. The detector identifies an NTAG215 on the 13.56 MHz band.

[![Tag detection showing an NTAG215 on 13.56 MHz and no response at 125 kHz](docs/screenshots/tag-detection.png)](docs/screenshots/tag-detection.png)

| Clone NFC sticker | Write a sticker |
| --- | --- |
| [![Verified copy of the text “Conference room” on a second sticker](docs/screenshots/clone-sticker.png)](docs/screenshots/clone-sticker.png) | [![Sticker editor showing the draft “Workshop schedule” and the destination’s current text](docs/screenshots/write-sticker.png)](docs/screenshots/write-sticker.png) |

## Use a tag

- **Tag detection** checks both frequencies with one scan. Choose **Compare another tag** to retain the first reading while scanning the second.
- **Clone NFC sticker** reads text or link records from a source sticker. Swap in a destination, inspect its existing content, then choose **Clone and verify**. Replacing existing content requires confirmation.
- **Write a sticker** lets you compose text, a link, or Wi-Fi settings. Inspect the destination before writing. CybNFC reads the sticker back to verify the result.
- **Door access** checks fob presence or a public identifier. The building administrator enrolls new fobs in the door system.

## Build locally

Run `swift test` for the hardware-independent test suites. Run `./make-app.sh` with Xcode installed to build a universal app for Apple silicon and Intel at `dist/CybNFC.app`.

## Create a notarized DMG

In GitHub Actions, open **Notarized macOS DMG** and select **Run workflow**. A version tag such as `v1.2.0` also starts a build. After tests pass, the workflow signs the app with Developer ID and hardened runtime, signs the disk image, submits it to Apple, staples the ticket and checks the image and mounted app with Gatekeeper.

The workflow publishes the verified DMG to GitHub Releases. For a manual run on a branch, it uses the version in `Assets/Info.plist` and tags the tested commit. Bump that version before releasing a new commit, or push a new version tag. Each run also retains an Actions artifact for 30 days.

The distribution bundle identifier is `io.github.xfreebird.cybnfc`. The signing step uses the repository secrets `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_P8`. The last value is the multiline PEM key used by App Store Connect.
