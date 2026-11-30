#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

build_args=(-c release --arch arm64 --arch x86_64)
swift build "${build_args[@]}" --product cybnfc
bin_dir="$(swift build "${build_args[@]}" --show-bin-path)"
app="dist/CybNFC.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_dir/cybnfc" "$app/Contents/MacOS/CybNFC"
install -m 644 Assets/CybNFC.icns Sources/CybNFCApp/Resources/TagStillLife.jpg "$app/Contents/Resources/"
install -m 644 Assets/Info.plist "$app/Contents/Info.plist"
architectures="$(xcrun lipo -archs "$app/Contents/MacOS/CybNFC")"
for required in arm64 x86_64; do
    [[ " $architectures " == *" $required "* ]] || { echo "Missing $required executable slice" >&2; exit 1; }
done
codesign --force --sign - "$app"
codesign --verify --strict "$app"
