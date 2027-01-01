#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$PWD/build/macos
package=$PWD/LimeIME-macOS
app=$out/LIME.app
export MACOSX_DEPLOYMENT_TARGET=13.0
mkdir -p "$out"

# Stop before the long build if lime.db is not complete.
if [[ -n "${LIME7_MODEL:-}" ]]; then /usr/bin/python3 scripts/phone_database.py --check "$LIME7_MODEL/lime.db"; fi

scripts/build_macos_core.sh
slices=()
for cpu in arm64 x86_64; do
    args=(--package-path "$package" --build-system native -c release --triple "$cpu-apple-macosx13.0")
    swift build "${args[@]}" --product LIME
    slices+=("$(swift build "${args[@]}" --show-bin-path)/LIME")
done

# Assemble in a temporary directory. A failed download or link leaves the last build available.
work=$(mktemp -d "$out/stage.XXXXXX")
trap 'rm -rf "$work"' EXIT
bundle="$work/LIME.app"
contents="$bundle/Contents"
res="$contents/Resources"
mkdir -p "$contents/MacOS" "$res"
cp "$package/Info.plist" "$contents"
plutil -lint "$contents/Info.plist"
xcrun lipo -create "${slices[@]}" -output "$contents/MacOS/LIME"
archs=$(xcrun lipo -archs "$contents/MacOS/LIME")
echo "LIME: $archs"
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]]
scripts/macos_resources.sh "$res" "$out"
# The Xcode project compiles the asset catalog; here the same images make the app icon.
mkdir "$work/AppIcon.iconset"
cp "$package"/Assets.xcassets/AppIcon.appiconset/*.png "$work/AppIcon.iconset/"
iconutil -c icns -o "$res/AppIcon.icns" "$work/AppIcon.iconset"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict --all-architectures "$bundle"
cp "$package"/{Install,Remove}.command "$work/"
mkdir "$work/scripts"
cp "$package/scripts/remove_orphans.sh" "$work/scripts/"
(
    cd "$work"
    # Mark the UTF-8 filename for extractors that default to CP437.
    python3 -I -c '
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
with ZipFile("LIME.zip", "x", ZIP_DEFLATED) as archive:
    for path in [Path("Install.command"), Path("Remove.command"), Path("scripts/remove_orphans.sh"), *sorted(Path("LIME.app").rglob("*"))]:
        if path.is_file():
            archive.write(path)
'
    /usr/bin/unzip -tq LIME.zip
)
if [[ -d "$app" ]]; then mv "$app" "$work/old.app"; fi
mv "$bundle" "$app"
mv "$work/LIME.zip" "$out/"
shasum -a 256 "$out/LIME.zip"
