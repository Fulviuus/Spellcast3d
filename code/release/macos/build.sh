#!/bin/bash
# Wrap a built Apple Silicon runtime zip in the native window.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
archive="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
version="$(basename "$archive" -macos-arm64.zip)"
version="${version#spellcast3d-}"
out="$(dirname "$archive")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/Spellcast3D.app"
contents="$app/Contents"
assets="$contents/Resources"
mkdir -p "$contents/MacOS" "$assets"
/usr/bin/unzip -q "$archive" -d "$work"
mv "$work/spellcast3d" "$assets/Runtime"
# The installer creates this file if missing. Preserve the artist's choices on updates.
rm "$assets/Runtime/spellcast3d-config.ini"
cp "$src/start.sh" "$assets/start.sh"
cp "$src/Info.plist" "$contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$contents/Info.plist"
icon="$work/Spellcast3D.iconset"
mkdir "$icon"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        sips -z "$pixels" "$pixels" "$assets/Runtime/code/spellcast/static/favicon.png" \
            --out "$icon/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$icon" -o "$assets/Spellcast3D.icns"
xcrun --sdk macosx swiftc -O -target arm64-apple-macos14 "$src/main.swift" -o "$contents/MacOS/Spellcast3D"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$work/app.zip"
mv "$work/app.zip" "$out/Spellcast3D-$version-macos-arm64-app.zip"
ditto "$app" "$out/Spellcast3D.app"
echo "$out/Spellcast3D.app"
