#!/bin/bash
# Sign and notarize the universal app staged by make-app.sh.
set -euo pipefail
trap 'printf "Release command failed at line %s (exit %s).\n" "$LINENO" "$?" >&2' ERR
cd "$(dirname "$0")/.."

: "${MACOS_CERTIFICATE_P12_BASE64:?Missing Developer ID certificate}"
: "${MACOS_CERTIFICATE_PASSWORD:?Missing certificate password}"
: "${APPLE_TEAM_ID:?Missing Apple team ID}"
: "${ASC_KEY_ID:?Missing App Store Connect key ID}"
: "${ASC_ISSUER_ID:?Missing App Store Connect issuer ID}"
: "${ASC_KEY_P8:?Missing App Store Connect signing key}"

app=dist/CybNFC.app
plist="$app/Contents/Info.plist"
bundle_id=io.github.xfreebird.cybnfc
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" == "$bundle_id" ]] || {
    echo "Unexpected app bundle identifier." >&2
    exit 1
}
architectures="$(xcrun lipo -archs "$app/Contents/MacOS/CybNFC")"
for required in arm64 x86_64; do
    [[ " $architectures " == *" $required "* ]] || { echo "Missing $required executable slice" >&2; exit 1; }
done

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
if [[ "${GITHUB_REF_TYPE:-}" == tag ]]; then version="${GITHUB_REF_NAME#v}"; fi
if [[ ! "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "Use a numeric app version, for example v1.2.0." >&2
    exit 1
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
if [[ -n "${GITHUB_RUN_NUMBER:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $GITHUB_RUN_NUMBER" "$plist"
fi

umask 077
work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/cybnfc-release.XXXXXX")"
keychain="$work/release.keychain-db"
mountpoint="$work/mounted"
prior_keychains="$work/prior-keychains.txt"
cleanup() {
    if mount | grep -Fq " on $mountpoint "; then hdiutil detach "$mountpoint" -quiet || true; fi
    /usr/bin/security delete-keychain "$keychain" >/dev/null 2>&1 || true
    if [[ -f "$prior_keychains" ]]; then
        /usr/bin/xargs /usr/bin/security list-keychains -d user -s < "$prior_keychains" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cert="$work/developer-id.p12"
authkey="$work/notary.p8"
printf '%s' "$MACOS_CERTIFICATE_P12_BASE64" | /usr/bin/base64 -D > "$cert"
printf '%s\n' "$ASC_KEY_P8" > "$authkey"
unset MACOS_CERTIFICATE_P12_BASE64 ASC_KEY_P8
keychain_password="$(openssl rand -hex 32)"
echo "Create and unlock the temporary signing keychain"
/usr/bin/security list-keychains -d user > "$work/keychain-list"
mv "$work/keychain-list" "$prior_keychains"
/usr/bin/security create-keychain -p "$keychain_password" "$keychain"
/usr/bin/xargs /usr/bin/security list-keychains -d user -s "$keychain" < "$prior_keychains"
/usr/bin/security set-keychain-settings -lut 3600 "$keychain"
/usr/bin/security unlock-keychain -p "$keychain_password" "$keychain"
echo "Import the Developer ID certificate and private key"
/usr/bin/security import "$cert" -k "$keychain" -t agg -f pkcs12 -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
echo "Grant codesign access to the imported signing key"
/usr/bin/security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
rm -f "$cert"
unset MACOS_CERTIFICATE_PASSWORD keychain_password

echo "Resolve the signing identity for the registered Apple team"
identity="$(/usr/bin/security find-identity -v -p codesigning "$keychain" |
    awk -v team="$APPLE_TEAM_ID" 'index($0,"Developer ID Application: ") && index($0,"(" team ")\042") {print $2}')"
if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo "Expected one valid Developer ID Application identity for the configured team." >&2
    exit 1
fi
umask 022
echo "Sign and verify the universal application"
codesign --force --keychain "$keychain" --sign "$identity" --options runtime --timestamp "$app"
codesign --verify --deep --strict --verbose=2 "$app"

artifact="CybNFC-$version-macOS-universal"
dmg="dist/$artifact.dmg"
mkdir -m 755 "$work/image"
ditto "$app" "$work/image/CybNFC.app"
ln -s /Applications "$work/image/Applications"
hdiutil create -srcfolder "$work/image" -volname CybNFC -fs HFS+ -format UDZO -ov "$dmg"
codesign --force --keychain "$keychain" --sign "$identity" --identifier "$bundle_id.dmg" --timestamp "$dmg"
codesign --verify --strict --verbose=2 "$dmg"

auth=(--key "$authkey" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
report="$work/notarization.json"
submission_exit=0
xcrun notarytool submit "$dmg" "${auth[@]}" --wait --timeout 55m --output-format json > "$report" || submission_exit=$?
submission_id="$(jq -r '.id // empty' "$report")"
status="$(jq -r '.status // empty' "$report")"
echo "Apple submission ${submission_id:-unavailable}: ${status:-no result}"
if [[ $submission_exit -ne 0 || "$status" != Accepted ]]; then
    if [[ -n "$submission_id" && "$status" == Invalid ]]; then
        xcrun notarytool log "$submission_id" "${auth[@]}" || true
    fi
    exit 1
fi

xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg"
mkdir "$mountpoint"
hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$mountpoint" -quiet
codesign --verify --deep --strict --verbose=2 "$mountpoint/CybNFC.app"
spctl --assess --type execute --verbose=4 "$mountpoint/CybNFC.app"
hdiutil detach "$mountpoint" -quiet

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    printf 'artifact_name=%s\ndmg_path=%s\nrelease_tag=v%s\n' "$artifact" "$dmg" "$version" >> "$GITHUB_OUTPUT"
    printf 'source_sha=%s\n' "$(git rev-parse HEAD)" >> "$GITHUB_OUTPUT"
fi
echo "Verified $dmg"
