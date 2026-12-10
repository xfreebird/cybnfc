# CybNFC for Windows

A native Windows port of CybNFC — no Swift runtime. The reader protocol is reimplemented in C#
(`CybNfc.Core`), with a headless CLI for validation and a WinUI 3 desktop app that mirrors the
macOS and Linux GUIs, including every cloning workflow.

```
windows/
  CybNfc.slnx                 solution (src/*)
  global.json                 pins the .NET 10 SDK feature band
  Directory.Build.props       shared language settings + version
  src/
    CybNfc.Core/              protocol core: framing, device ops, NDEF, sticker/fob transports
    CybNfc.Cli/               headless validator (AssemblyName: cybnfc)
    CybNfc.App/               WinUI 3 desktop app (AssemblyName: CybNFC)
  tests/
    CybNfc.Tests/             xUnit port of the Swift core tests (53 cases)
```

## Layout of the core

`CybNfc.Core` is a faithful translation of the Swift `CybNFCKit`:

| C# file | Swift source | Purpose |
| --- | --- | --- |
| `CybFrame.cs` | `CybFrame.swift` | `55 / cmd / len / data / ~x / x` encode + parse |
| `CybDevice.cs` | `CybDevice.swift` | request/response state machine, connect/disconnect |
| `HidTransport.cs` | `HIDBackend+*.swift` | USB HID via **HidSharp** (hidraw-equivalent on Windows) |
| `DeviceOps.cs` | `Device+Mifare.swift` etc. | version/beep/self-check, MIFARE read/clone, 125 kHz |
| `DoorFobOps.cs` | `Device+DoorFob.swift`, `Device+PublicIdentifier.swift` | fob scan/clone, band detection, public UID |
| `Ndef.cs` | `NDEF.swift` | NDEF builders + sticker-content parsing |
| `Type2Sticker.cs` | `Type2Sticker.swift` | NTAG21x memory-image parsing + write planning |
| `StickerTransport.cs` | `Device+Sticker.swift` | NTAG read/write, public-NTAG215 path |
| `Models.cs`, `Commands.cs`, `Errors.cs` | `Models.swift` | value types, command codes, typed errors |

The HID transport uses the [HidSharp](https://www.nuget.org/packages/HidSharp) library, which wraps
hidraw/IOKit/Win32 HID, so no hand-written Win32 `hid.dll`/SetupAPI P/Invoke is needed. `CybNfc.Core`
itself targets plain `net10.0` (no `-windows`), so the tests and CLI also build and run on macOS and
Linux; only the WinUI app is Windows-only.

## Target frameworks

Everything targets **.NET 10**. `CybNfc.Core`, `CybNfc.Cli` and `CybNfc.Tests` are plain `net10.0`;
only `CybNfc.App` is `net10.0-windows10.0.19041.0` (WinUI needs the platform-versioned TFM). The App
pins `Microsoft.WindowsAppSDK` 1.8.260921001 and `Microsoft.Windows.SDK.BuildTools` 10.0.26100.7705 —
the combination verified building and running on the Windows 11 ARM64 test VM (see `esemnbun-test-vms`).
If you build with a different .NET SDK, retarget all four projects together.

## Build & run (in the Windows VM)

```powershell
cd windows
dotnet restore CybNfc.slnx

# Headless validation against the real reader (plug in USB 0483:4343 first)
dotnet run --project src/CybNfc.Cli -- ver
dotnet run --project src/CybNfc.Cli -- sticker
dotnet run --project src/CybNfc.Cli -- fob
#   set CYB_TRACE=1 to log every HID frame to stderr
$env:CYB_TRACE=1; dotnet run --project src/CybNfc.Cli -- raw 54 00

# Unit tests (run anywhere — net10.0)
dotnet test tests/CybNfc.Tests

# WinUI desktop app (ARM64 VM)
dotnet build src/CybNfc.App -c Debug -p:Platform=ARM64
.\src\CybNfc.App\bin\ARM64\Debug\net10.0-windows10.0.19041.0\CybNFC.exe
```

On an x64 host use `-p:Platform=x64` and the matching `bin\x64\...` path. GUI apps must be launched
from the interactive desktop session, not over SSH. Unexpected startup failures are appended to
`%LOCALAPPDATA%\CybNFC\cybnfc.log`.

### CLI commands

`ver`, `beep`, `find`, `selfcheck`, `mifare-id`, `mifare-read [out.mfd]`, `scan`, `lf`, `fob`,
`frequencies`, `public-id`, `sticker`, `sticker-url <url>`, `raw <cmdHex> [dataHex]`.

## App panels

Tag detection · Door fob (guided clone) · Clone sticker (guided) · Write a sticker (NTAG
editor) · Device (firmware / beep / self-check) · MIFARE Classic (identify / read / save `.mfd` /
clone to magic card) · 125 kHz (read + clone) · Key recovery (dictionary / darkside) · Raw console
(framed commands + live wire trace).

## Releasing (MSIX)

`.github/workflows/release.yml` builds all three platforms on a `v*` tag and publishes one GitHub
Release. The Windows job runs `windows/scripts/package-msix.ps1 -Platforms x64`, which produces a
self-contained single-project MSIX (the Windows App SDK is bundled, so it sideloads without a
separate runtime) at `dist/windows/CybNFC-<version>-x64.msix`, and uploads it as
`CybNFC-<version>-x64-unsigned.msix`.

To build locally:

```powershell
windows\scripts\package-msix.ps1 -Platforms x64           # or arm64, or both
```

### Signing

CI builds the MSIX **unsigned** — an unsigned MSIX can be inspected but not installed. It is then
code-signed **on macOS** with the owner's **Certum** code-signing certificate (SimplySign + Jsign) and
the signed package replaces the unsigned one on the release. The full, verified procedure is in
[`.agents/skills/cybnfc-certum-sign`](../.agents/skills/cybnfc-certum-sign/SKILL.md); in short:

```sh
# Download the unsigned MSIX, confirm its Publisher equals the cert subject, then:
java -jar jsign.jar --storetype PKCS11 --keystore pkcs11.cfg --storepass '' --alias <cert-serial> \
  --replace --alg SHA256 --tsaurl http://time.certum.pl --tsmode RFC3161 --name CybNFC \
  CybNFC-<version>-x64.msix
osslsigncode verify -CAfile "$(brew --prefix)/etc/ca-certificates/cert.pem" -in CybNFC-<version>-x64.msix
GH_HOST=github.com gh release upload v<version> CybNFC-<version>-x64.msix --clobber
```

A sideload MSIX only installs if `Identity/@Publisher` **equals the signing certificate's Subject**, so
the CI build must bake the right publisher. Set the repository variable `CYBNFC_MSIX_PUBLISHER`
(Settings → Secrets and variables → Actions → Variables) to the cert's `X509Certificate2.Subject`
(use `S=` for stateOrProvince, not `ST=`); the workflow stamps it into the manifest before building.
`CYBNFC_MSIX_IDENTITY` and `CYBNFC_MSIX_PUBLISHER_DISPLAY_NAME` are optional overrides.

`package-msix.ps1 -Sign -Thumbprint <tp>` remains available for signing on Windows with `signtool`
against a certificate in the local store. Certificate material never lives in the repo.

The visual assets (`src/CybNfc.App/Assets/*.png`) are tiles derived from the macOS app icon;
`Package.appxmanifest` carries the MSIX identity and declares `runFullTrust` (the app runs outside
the app container so HidSharp can open the reader's raw HID device).

## Note on cloning

The cloning workflows copy credentials. Only clone tags and fobs you own or are explicitly
authorised to copy.
