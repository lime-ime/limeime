#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$PWD/build/macos
package=$PWD/LimeIME-macOS
app=$out/LIME.app
if [[ ${LIME_DEV_CORE:-} != 1 ]]; then
    echo "Set LIME_DEV_CORE=1 to build the development version for a disposable profile." >&2
    exit 1
fi
: "${LIME_DATABASE:?Supply an approved public common lime.db}"
: "${LIME_DATABASE_SHA256:?Supply the SHA-256 of the approved seed}"
[[ "$LIME_DATABASE_SHA256" =~ ^[a-f0-9]{64}$ ]]
: "${LIME_DATABASE_NOTICE:?Supply the seed license and notices}"
test -f "$LIME_DATABASE" && test -f "$LIME_DATABASE_NOTICE"
export MACOSX_DEPLOYMENT_TARGET=13.0
mkdir -p "$out"

scripts/build_macos_core.sh
slices=()
for cpu in arm64 x86_64; do
    args=(--package-path "$package" --build-system native -c release --triple "$cpu-apple-macosx13.0")
    swift build "${args[@]}" --product LIME
    slices+=("$(swift build "${args[@]}" --show-bin-path)/LIME")
done

# Assemble in a temporary directory. A failed link or verification leaves the last build available.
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
cp "$package/InputMenu16.tiff" "$res/"

cp "$LIME_DATABASE" "$res/lime.db"
printf '%s  %s\n' "$LIME_DATABASE_SHA256" "$res/lime.db" | shasum -a 256 -c -
{
    printf '# LIME for macOS\n\n## 版權說明\n\n'
    for notice in LICENSE.md native/lime-core/LICENSE native/lime-core/THIRD_PARTY_NOTICES.md; do
        cat "$notice"
        printf '\n\n'
    done
    cat "$LIME_DATABASE_NOTICE"
} > "$res/README.md"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict --all-architectures "$bundle"
cp "$package"/{Install,Remove}.command "$work/"
(
    cd "$work"
    /usr/bin/zip -q -r LIME.zip LIME.app Install.command Remove.command
    /usr/bin/unzip -tq LIME.zip
)
if [[ -d "$app" ]]; then mv "$app" "$work/old.app"; fi
mv "$bundle" "$app"
mv "$work/LIME.zip" "$out/"
shasum -a 256 "$out/LIME.zip"
