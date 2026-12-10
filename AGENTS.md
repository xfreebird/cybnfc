# AGENTS.md — CybNFC

Guidance for AI agents (Claude, Copilot, Codex, …) working in this repo. Same weight as a project
`CLAUDE.md`; on conflict, an explicit user instruction wins.

## What this is

CybNFC drives a cheap USB NFC reader/copier (Camelote/CYB "NFC-X", USB `0483:4343`). One shared Swift
core, three native desktop front ends:

- **macOS** — SwiftUI app `cybnfc` + `cybnfc-cli`, on `CybNFCKit` (IOKit HID + CryptoKit). Root
  `Package.swift` (package name **`cybnfc`** — the checkout directory basename must stay `cybnfc`).
- **Linux** — GTK4 / libadwaita app under `linux/` on `CybNFCKit` (hidapi via the `CHID` system
  library + swift-crypto).
- **Windows** — .NET / WinUI app under `windows/` (its own C# core `CybNfc.Core`; no Swift).

`Sources/` (CybNFCKit, CybNFCApp, CybNFCCLI, CHID) and `Tests/` are the Swift tree. `scripts/` and
`make-app.sh` build/notarize the macOS app; `linux/packaging/` and `windows/scripts/` package the ports.

## Build & test

- **macOS:** `swift build` / `swift test`; `./make-app.sh` bundles the app; `scripts/notarize-dmg.sh`
  notarizes (version from the tag, `${GITHUB_REF_NAME#v}`).
- **Linux:** `swift build -c release --static-swift-stdlib` (no Swift-runtime dep; only GTK4,
  libadwaita and hidapi are dynamic). `linux/packaging/make-tarball.sh` builds the portable tarball;
  `make-packages.sh` builds the `.deb` + `.rpm` via **nfpm** (no dpkg/rpmbuild needed).
- **Windows:** `dotnet test windows/tests/...`; `windows/scripts/package-msix.ps1 -Platforms x64`
  builds a self-contained single-project MSIX.

Verify Linux/Windows behaviour on the real OSes with the `esemnbun-test-vms` skill (Fedora + Windows 11
ARM64 under QEMU on the MacBook Air). Never `pkill -f` a VM (use `pkill -x` / target by `-name`).

## CI & release

- `.github/workflows/ci.yml` — on PRs and `main`: unit tests + a packaging dry run for all three
  platforms. No signing or publishing.
- `.github/workflows/release.yml` — on a `v*` tag: builds + publishes the GitHub release (macOS DMG,
  Linux tarball + `.deb` + `.rpm`, Windows **unsigned** MSIX). Derive the version from `$GITHUB_REF`
  (`GITHUB_REF_TYPE` is unreliable in container jobs). Use pinned action SHAs.
- The release's Windows MSIX is then **code-signed on macOS with Certum** and the signed package
  replaces the unsigned one — see **[`.agents/skills/cybnfc-certum-sign`](.agents/skills/cybnfc-certum-sign/SKILL.md)**.
  The manifest `Publisher` must equal the cert subject; CI stamps it from the repo variable
  `CYBNFC_MSIX_PUBLISHER`.

## Website

The landing page at <https://xfreebird.github.io/cybnfc/> is the single static file `site/index.html`
(no build step, no external assets). `.github/workflows/pages.yml` deploys `site/` to GitHub Pages on
pushes to `main` that touch it. `site/screenshots` is a symlink to `docs/screenshots`, shared with the
README. Only `site/` is published — `docs/` also holds report images, so never point Pages at it.

- **Download links are resolved in the browser from the latest GitHub release by asset-name pattern**
  (`*.dmg`, `*-x64.msix`, `*_amd64.deb`, `*.x86_64.rpm`, `*linux-x86_64.tar.gz`), so a release needs no
  site change. Renaming a release asset means updating `PATTERNS` in `site/index.html`; until then that
  button falls back to the release page. The `-x64-unsigned.msix` CI build is deliberately not matched.
- Keep the page's claims in step with the README's Status section (what is verified on hardware).
- Preview: `cd site && python3 -m http.server`.

## Conventions

- **Commit messages / PRs: no AI identity or attribution** (no `Co-Authored-By: Claude`, no "Generated
  with …"). Write as the repo owner. Commit/push only when asked; branch first on `main`.
- Treat the owner's private email as private; package maintainer fields use the GitHub `noreply` form.
- Secrets (PINs, cert material, tokens) never go in command lines, files, logs or commits. The signing
  path reads a cloud token through SimplySign; nothing secret lands in the repo.
- Use `GH_HOST=github.com` for all `gh`/git operations against this repo so the main Mac's enterprise
  `gh` session is never disturbed.
