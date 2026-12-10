# CybNFC — cross-platform client for the Camelote / CYB "NFC-X / NFC ultra" reader

A native app (and matching CLI) for the cheap USB NFC copier that enumerates as
**USB `0483:4343` "TCC-TSY-TBY"** (manufacturer `CYBDZKJ-BSJ`, Chinese "NFC tools" firmware, CH58x MCU).
The vendor only ships a Windows tool and an Android app; this is a from-scratch replacement for
**macOS, Windows and Linux**, with the full feature set — including every cloning workflow — on all three.

**[Download for macOS, Windows and Linux at xfreebird.github.io/cybnfc](https://xfreebird.github.io/cybnfc/)**,
or pick a build from [GitHub Releases](https://github.com/xfreebird/cybnfc/releases/latest).

## Platforms

| Platform | GUI | Shared code | Where it lives |
|----------|-----|-------------|----------------|
| **macOS 14+** | SwiftUI | `CybNFCKit` (Swift) | `Sources/`, root `Package.swift` |
| **Linux** | GTK4 / libadwaita (Swift) | `CybNFCKit` (Swift, hidapi backend) | [`linux/`](linux/) |
| **Windows 10/11** | WinUI 3 (C#) | `CybNfc.Core` (C#, HidSharp) | [`windows/`](windows/) |

The macOS and Linux apps share the Swift `CybNFCKit` core (the HID transport is abstracted behind a
backend: IOKit on macOS, hidapi on Linux). Windows is a standalone C# reimplementation of the same
protocol — no Swift runtime — so the wire framing, device operations, NDEF handling and the NTAG /
door-fob transports are ported file-for-file into `CybNfc.Core`, exercised by a headless CLI and a
WinUI 3 app that mirrors the macOS/Linux panels. See [`windows/README.md`](windows/README.md) and
[`linux/README.md`](linux/README.md) for building each.

> **Authorised use only.** This drives an RFID card copier, including MIFARE Classic key-recovery
> attacks and 125 kHz badge cloning. Use it only on cards and access-control systems you own or are
> explicitly authorised to test. You are responsible for how you use it.

## Screenshots

These screenshots show the native macOS app with simulated reader responses and sample tag data.

<a href="docs/screenshots/tag-detection.png"><img src="docs/screenshots/tag-detection.png" width="960" alt="Tag detection showing an NTAG215 response at 13.56 MHz and no response at 125 kHz"></a>

<table>
  <tr>
    <td><strong>Verified sticker copy</strong><br><a href="docs/screenshots/clone-sticker.png"><img src="docs/screenshots/clone-sticker.png" width="460" alt="The destination sticker's text matches the captured source text"></a></td>
    <td><strong>Sticker editor</strong><br><a href="docs/screenshots/write-sticker.png"><img src="docs/screenshots/write-sticker.png" width="460" alt="A draft text record and the destination sticker's existing content"></a></td>
  </tr>
  <tr>
    <td><strong>Fob ID matched</strong><br><a href="docs/screenshots/fob-id-matched.png"><img src="docs/screenshots/fob-id-matched.png" width="460" alt="Fob read-back showing that the ID matches the captured source"></a></td>
    <td><strong>Sticker replacement review</strong><br><a href="docs/screenshots/sticker-replacement.png"><img src="docs/screenshots/sticker-replacement.png" width="460" alt="An empty NFC message with residual data and a button to review replacement"></a></td>
  </tr>
</table>

## What it does

The app opens **Tag detection** and connects to the USB reader. Switch between workflows in the sidebar. Scan results stay available while you move between them.

- **Tag detection** checks 125 kHz and 13.56 MHz NFC-A independently. Place one tag on the reader and choose **Detect tag**. To check which frequencies two tags share, choose **Compare another tag** and scan the second tag.
- **Clone door fob** supports 125 kHz EM4100 or HID Prox sources and writable T5577/EM4305 blanks. Confirmation applies to the last destination check. The app scans again before writing and stops if it sees the source ID or a different response. Two silent blanks are indistinguishable to the reader. **Fob ID matched** means the reader saw the source ID after the write. The default activity log omits that ID. The write path still awaits verification on a physical blank. For systems that enroll fobs by ID, such as ELECTRA intercoms, register the fob with the building administrator or installer. [ELECTRA tag specifications](https://www.electra.ro/en/produse/video-and-audio-door-phones/pass-digital-system/tag-elt-000-2)
- **Clone NFC sticker** copies text and link records between NTAG213, NTAG215 and NTAG216 stickers, including records that exactly fill the available message space. Choose **Read source sticker**, swap in the destination and choose **Check destination**. If an interrupted write left data behind an empty message, **Replace content…** asks before erasing those bytes. The app checks the cleanup and the copied message on read-back before showing **Clone verified**. From **Write a sticker**, **Clone this sticker** uses the content you just inspected as the source.

| Area | Features |
|------|----------|
| **Device** | Identify (model/firmware), beep/find, host-takeover, activity log, live wire-frame trace |
| **MIFARE Classic** | Identify (UID/ATQA/SAK), read full card with default/known keys, read/write blocks, export `.mfd`, clone to magic cards (UID/CUID/FUID) |
| **Key recovery** | Dictionary + reader scan (0x62), nested attack (0x64), darkside/MFOC (0x61) — recovers keys you don't have |
| **Write a sticker** | Inspect an NTAG213/215/216 and write a link, text, or Wi-Fi settings with read-back verification |
| **Clone door fob** | Guided 125 kHz EM4100 / HID Prox capture, destination check, write + read-back verification |
| **125 kHz** | Read EM4100 / HID Prox, clone onto T5577 / EM4305 blanks |
| **Raw console** | Send any firmware command frame and decode the reply — the ground-truth tool |

The H00 ("NFC-X") hardware has **no smartcard / CPU-card (ISO 14443-4 APDU) path**; those features exist
only on H10 ("NFC ultra"). The app detects this from the version and disables what the hardware can't do.
(This is also why this reader cannot talk to the Moldovan eID.)

## The wire protocol (reverse-engineered)

From the vendor's `Cyb_Nfctool.exe` (Qt5 + hidapi, full debug info) and confirmed live:

```
HID: 64-byte output/input reports, no report IDs, carrying a raw byte stream.
Frame:  55 | cmd(BE16) | len(BE16) | data[len] | ~x | x
        x = XOR of the first (len & 0xFF) data bytes   (firmware quirk: only the low byte of len)
```

`CybFrame` (encode/parse) and the `GET_VER` exchange are **verified byte-for-byte** against an `H00S02`
unit and covered by unit tests. Host-takeover (`0x51`) is enabled on connect — the HF/NTAG/LF command
paths only respond once the reader is under host control, exactly as the vendor tool does.

Command codes (`Cmd`) come from the vendor binary's debug info. The guided NFC sticker flow uses the vendor
host’s standard and compact NTAG packet layouts, checks the per-page results, and verifies the destination
by reading back its UID and NDEF message. Legacy helpers marked as derived still use reconstructed layouts.

## Build & run

```bash
swift test                 # hardware-independent test suites (no device needed)
./make-app.sh              # builds a universal dist/CybNFC.app (Apple silicon + Intel)
open dist/CybNFC.app

# headless front end, handy for protocol work:
swift run cybnfc-cli ver
swift run cybnfc-cli raw 54 00           # send cmd 0x54 payload 0x00
swift run cybnfc-cli fob                 # capture the 125 kHz door fob on the reader
swift run cybnfc-cli lf-scan             # raw streaming LF scan updates, both modes
CYB_TRACE=1 swift run cybnfc-cli mifare-id
```

Requires macOS 14+ and Xcode's Swift toolchain. HID access needs no special entitlement for this
vendor device (it is not a keyboard/mouse). A data-capable USB cable is required.

## Layout

```
Sources/CybNFCKit/   protocol + device I/O + operations + NDEF (the reusable core)
  CybFrame.swift       framing (verified)          Device+System.swift   version/beep/takeover
  CybDevice.swift      HID transport (verified)    Device+Mifare.swift   MIFARE + attacks + clone
  Commands.swift       firmware command codes      Device+NtagLF.swift   NTAG/NDEF + 125 kHz
  Device+DoorFob.swift 125 kHz fob capture/clone   Device+PublicIdentifier.swift  public ID + band scan
  Models.swift / NDEF.swift
Sources/CybNFCApp/   SwiftUI app (App, AppModel, Views)
Sources/CybNFCCLI/   command-line front end
Tests/               frame + NDEF round-trip tests
```

## Status

- **Verified live:** device discovery, framing/checksum, `GET_VER`, beep, host-takeover, and that the
  MIFARE/NTAG/LF command paths respond once takeover is on. The guided door-tag view detected a
  physical 125 kHz fob with the H00S02 reader. The independent frequency scan detected that fob
  at 125 kHz and an NTAG215 sticker at 13.56 MHz. On the same reader, the sticker editor wrote and
  verified an NDEF text record on a physical NTAG215. The test restored and verified the original
  public data afterward.
- **Verified live (door fob read path):** the streaming 125 kHz scan (cmd 0x72, payload `[mode, 1]`) was
  captured to completion (`run_done`) on the H00S02 with a physical EM4100 fob: mode 0 detects it,
  mode 1 (HID) does not. The final 24-byte record carries the ID in two little-endian 32-bit fields at
  offsets 8 and 12. The test fixtures use a synthetic ID. `cybnfc-cli fob` reproduces the
  capture stably across runs. The single-shot payload `[mode, 0]` returns the same ID fields, and cmd 0x71
  returns a static reader capability table (T55x7 / F8xxx / EM4x05 / T5555, 125–500 kHz) — it does not
  identify the blank on the antenna. The decimal ID decoding is inferred from one live capture (no printed
  ID on the test fob); cloning echoes the raw record, so it does not depend on the display decoding.
- **Door fob write status.** The write layout is inferred. Software fixtures exercise changed destinations,
  stale confirmations, source detection and ID read-back. Hardware validation requires a physical writable blank.
- **Covered by software fixtures:** public ISO 14443-A ID parsing, NTAG sticker transfers, standard and
  compact reader response parsing, and 125 kHz door-fob transfers. A physical source-to-destination transfer
  still needs a pair of stickers or a writable fob blank.

## Create a notarized DMG

In GitHub Actions, open **Notarized macOS DMG** and select **Run workflow**. A version tag such as `v1.2.0` also starts a build. After tests pass, the workflow signs the app with Developer ID and hardened runtime, signs the disk image, submits it to Apple, staples the ticket and checks the image and mounted app with Gatekeeper.

The workflow publishes the verified DMG to GitHub Releases. For a manual run on a branch, it uses the version in `Assets/Info.plist` and tags the tested commit. Bump that version before releasing a new commit, or push a new version tag. Each run also retains an Actions artifact for 30 days.

The distribution bundle identifier is `io.github.xfreebird.cybnfc`. The signing step uses the repository secrets `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_P8`. The last value is the multiline PEM key used by App Store Connect.