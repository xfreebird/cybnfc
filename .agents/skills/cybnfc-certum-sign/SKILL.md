---
name: cybnfc-certum-sign
description: Code-sign and verify the CybNFC Windows MSIX from macOS using Certum SimplySign Desktop and Jsign, then upload it to the GitHub release. Use for release signing of the Windows installer; macOS DMG notarization is a separate step.
---

# Certum signing for the CybNFC MSIX on macOS

CI builds the Windows MSIX **unsigned**; it is code-signed on macOS with the owner's Certum
code-signing certificate and the signed package replaces the unsigned one on the release. This is the
same tool-chain eSemnBun uses — see its `esemnbun-certum-sign` skill for the general path; this file
records the CybNFC-specific details and the one gotcha that bit us.

Verified 2026-12-10 on Apple Silicon with SimplySign Desktop, its universal PKCS#11 library
`/usr/local/lib/libSimplySignPKCS.dylib`, OpenJDK 21, Jsign 7.6 and osslsigncode 2.16. Discover the
installed versions and the certificate identity rather than trusting these as permanent.

## The MSIX publisher gotcha (read this first)

A sideload MSIX only installs if its manifest `Identity/@Publisher` **equals the signing
certificate's Subject**. jsign enforces the same rule and refuses to sign a mismatched package
(`The app manifest publisher name (...) must match the subject name of the signing certificate`).

- The Certum "Open Source Code Signing" certificate's subject, in Windows' canonical (`S=`) form, is:
  `CN=Open Source Developer Nicolae Ghimbovschi, O=Open Source Developer, L=Chisinau, S=Chisinau, C=MD`
- Use `S=` for stateOrProvince, **not** `ST=`. Both jsign (BouncyCastle `X500Name.equals`) and Windows
  accept the `S=` form; it is what `X509Certificate2.Subject` emits, so it is guaranteed correct for
  Windows. (`ST=` is only jsign's *render* of the cert; don't bake it into the manifest.)
- CI stamps the manifest from the repo variable **`CYBNFC_MSIX_PUBLISHER`** (Settings → Secrets and
  variables → Actions → Variables), which is set to the subject above. `package-msix.ps1` defaults to a
  placeholder (`CN=eSemnBun`) when the variable is unset — that placeholder is **not signable** with
  this certificate. If a downloaded unsigned MSIX carries any other publisher, do **not** sign it:
  fix `CYBNFC_MSIX_PUBLISHER` and re-run the release so makeappx rebuilds the manifest + block map.
- If the certificate is ever reissued with a different subject, update `CYBNFC_MSIX_PUBLISHER` to the
  new `X509Certificate2.Subject` and rebuild before signing.

## Connect and discover the token

Connect the menu-bar **SimplySign Desktop** with the owner's SimplySign account and a fresh
phone-generated one-time code (the PKCS#11 library only relays to the running, connected app; it
cannot log in). Never capture OTP seeds, QR codes or tokens.

```sh
pkcs11-tool --module /usr/local/lib/libSimplySignPKCS.dylib -L   # expect a CERTUM "Code Signing" token
```

`No slots` → the desktop app is not connected; fix that, do not probe a physical card. The cloud token
is pinless (PIN min/max `0/0`); do not guess a PIN or retry an authentication error.

Bind with a PKCS#11 config kept out of the repo (e.g. under the scratchpad or an ignored `.local/`):

```text
name = SimplySign
library = /usr/local/lib/libSimplySignPKCS.dylib
slotListIndex = 0
```

Resolve the JDK and jar, then list the alias (the cert serial) and **verify the subject/fingerprint
match the intended certificate before signing** — never pick an alias just because it is first:

```sh
export SIGNING_JAVA_HOME="$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home"
JSIGN_JAR="$(brew --prefix jsign)/libexec/jsign-7.6.jar"
"$SIGNING_JAVA_HOME/bin/keytool" -list -storetype PKCS11 -keystore NONE \
  -providerClass sun.security.pkcs11.SunPKCS11 -providerArg ./pkcs11.cfg -storepass ''
```

## Sign and verify

Download the unsigned MSIX from the release and confirm its manifest publisher equals the cert subject
(`unzip -p CybNFC-*-x64-unsigned.msix AppxManifest.xml | grep -o 'Publisher="[^"]*"'`). Then sign a copy
named without `-unsigned`:

```sh
cp CybNFC-<v>-x64-unsigned.msix CybNFC-<v>-x64.msix
"$SIGNING_JAVA_HOME/bin/java" -Djava.net.useSystemProxies=false -jar "$JSIGN_JAR" \
  --storetype PKCS11 --keystore ./pkcs11.cfg --storepass '' --alias <cert-serial> \
  --replace --alg SHA256 --tsaurl http://time.certum.pl --tsmode RFC3161 \
  --name CybNFC --url https://github.com/xfreebird/cybnfc CybNFC-<v>-x64.msix
```

`--replace` drops any previous signature on the copy. Direct `java` (not the Homebrew `jsign` launcher)
avoids its system-proxy default. Verify with an independent verifier using a maintained CA bundle
(macOS' default `/etc/ssl/cert.pem` lacks Certum Trusted Network CA 2):

```sh
CA="$(brew --prefix)/etc/ca-certificates/cert.pem"
osslsigncode verify -CAfile "$CA" -TSA-CAfile "$CA" -in CybNFC-<v>-x64.msix   # expect "Succeeded"
```

Require `Signature verification: ok`, a verified RFC3161 timestamp, the Certum publisher subject, and
`Succeeded`. Then publish and remove the stale unsigned asset:

```sh
GH_HOST=github.com gh release upload v<v> CybNFC-<v>-x64.msix --repo xfreebird/cybnfc --clobber
GH_HOST=github.com gh release delete-asset v<v> CybNFC-<v>-x64-unsigned.msix --repo xfreebird/cybnfc --yes
```

(Always `GH_HOST=github.com` so the main Mac's enterprise `gh` session is never touched.)

No private key or exportable PFX is obtained from SimplySign; certificate material never lives in the
repo. A signing test does not authorize publishing a release — publish only when asked. Signing does
not establish SmartScreen reputation; it only lets the MSIX install (the Certum chain is in the Windows
Trusted Root program).
