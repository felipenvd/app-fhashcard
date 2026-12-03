#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
configuration="${1:-release}"
swift build --configuration "$configuration"
bin_dir="$(swift build --configuration "$configuration" --show-bin-path)"

out="$PWD/.build/App"
app="$out/Recall.app"
mkdir -p "$out"
staging="$(mktemp -d "$out/.recall.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Recall.app"
licenses="$bundle/Contents/Resources/Licenses"
mkdir -p "$bundle/Contents/MacOS" "$licenses"
cp "$bin_dir/Recall" "$bundle/Contents/MacOS/Recall"
cp -R "$bin_dir/Recall_Recall.bundle" "$bundle/Contents/Resources/"
cp App/Info.plist "$bundle/Contents/Info.plist"
cp LICENSE "$licenses/Recall.txt"
cp .build/checkouts/ZIPFoundation/LICENSE "$licenses/ZIPFoundation.txt"
cp .build/checkouts/swift-fsrs/LICENSE "$licenses/Swift-FSRS.txt"
cp .build/checkouts/zstd/LICENSE "$licenses/Zstandard.txt"
cp App/Phosphor-LICENSE.txt "$licenses/Phosphor.txt"

swift App/DrawIcon.swift "$staging/icon.png"
mkdir "$staging/AppIcon.iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$staging/icon.png" --out "$staging/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    doubled=$((size * 2))
    sips -z "$doubled" "$doubled" "$staging/icon.png" --out "$staging/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$staging/AppIcon.iconset" -o "$bundle/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

if [[ -e "$app" ]]; then mv "$app" "$staging/previous.app"; fi
if ! mv "$bundle" "$app"; then
    if [[ -e "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
    exit 1
fi
printf '%s\n' "$app"
