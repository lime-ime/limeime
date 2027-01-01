#!/bin/bash
# The installer package of LIME for the Mac. See docs/LIME_MACOS_INSTALLER.md.
#   build_macos_pkg.sh                      archives the app (ad hoc) and writes an unsigned package
#   build_macos_pkg.sh --app LIME.app --out FILE.pkg --sign IDENTITY --keychain KEYCHAIN
#   --scripts DIR                           the folder with postinstall, instead of LimeIME-macOS/Installer
# JOBS limits the build jobs.
set -euo pipefail
# The modes of the folders in the package. The release script has a private umask.
umask 022
root=$(cd "$(dirname "$0")/.." && pwd)
app='' pkg='' identity='' keychain='' scripts=$root/LimeIME-macOS/Installer
while [[ $# -gt 0 ]]; do
    case $1 in
        --app) app=$2 ;;
        --out) pkg=$2 ;;
        --sign) identity=$2 ;;
        --keychain) keychain=$2 ;;
        --scripts) scripts=$2 ;;
        *) echo "error: unknown argument $1" >&2; exit 2 ;;
    esac
    shift 2
done
work=$(mktemp -d "${TMPDIR:-/tmp}/lime-pkg.XXXXXX")
trap 'rm -rf "$work"' EXIT

if [[ -z "$app" ]]; then
    jobs=()
    if [[ -n "${JOBS:-}" ]]; then jobs=(-jobs "$JOBS"); export CARGO_BUILD_JOBS=$JOBS; fi
    xcodebuild -project "$root/LimeIME-macOS/LimeMac.xcodeproj" -scheme LIME-macOS -configuration Release \
        -destination 'generic/platform=macOS' -derivedDataPath "$work/derived" -archivePath "$work/LIME.xcarchive" \
        ${jobs[@]+"${jobs[@]}"} CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
        archive
    app=$work/LIME.xcarchive/Products/Applications/LIME.app
fi

codesign --verify --strict --all-architectures "$app"
archs=$(xcrun lipo -archs "$app/Contents/MacOS/LIME")
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || { echo "error: LIME.app is not universal: $archs" >&2; exit 1; }
for file in lime.db emoji.bin 版權說明.md InputMenu16.tiff; do
    [[ -s "$app/Contents/Resources/$file" ]] || { echo "error: LIME.app lacks $file" >&2; exit 1; }
done
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist").$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
if [[ -z "$pkg" ]]; then pkg=$root/build/macos/LIME-$version-unsigned.pkg; fi
mkdir -p "$(dirname "$pkg")" "$work/root"
ditto --norsrc --noextattr "$app" "$work/root/LIME.app"

# Without the first, Installer can write over another copy of LIME.app instead of the one in /Library/Input Methods.
# Without the second, it keeps an installed copy that has a higher version, and still reports success.
pkgbuild --analyze --root "$work/root" "$work/components.plist"
index=0
while plutil -extract "$index" xml1 -o /dev/null "$work/components.plist" 2>/dev/null; do
    plutil -replace "$index.BundleIsRelocatable" -bool NO "$work/components.plist"
    plutil -replace "$index.BundleIsVersionChecked" -bool NO "$work/components.plist"
    index=$((index + 1))
done

# Only a product package can show text. The component keeps the identifier and so the receipt.
COPYFILE_DISABLE=1 pkgbuild --root "$work/root" --component-plist "$work/components.plist" \
    --scripts "$scripts" --identifier org.limeime.inputmethod.LIME.pkg --version "$version" \
    --install-location "/Library/Input Methods" "$work/LIME-component.pkg"
mkdir "$work/resources"
cat > "$work/resources/conclusion.html" <<'HTML'
<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>body { font: 13px -apple-system; } @media (prefers-color-scheme: dark) { body { color: #eee; } }</style></head>
<body>
<p>已安裝 LIME。請在「系統設定」→「鍵盤」→「輸入方式」→「編輯」按 ＋，加入 LIME。</p>
<p>若未顯示 LIME，請登出再登入。</p>
</body></html>
HTML
productbuild --synthesize --package "$work/LIME-component.pkg" "$work/distribution.xml"
sed -i '' 's|</installer-gui-script>|    <title>LIME</title>\
    <conclusion file="conclusion.html" mime-type="text/html"/>\
</installer-gui-script>|' "$work/distribution.xml"

sign=()
if [[ -n "$identity" ]]; then sign=(--sign "$identity" --timestamp); fi
if [[ -n "$keychain" ]]; then sign+=(--keychain "$keychain"); fi
productbuild --distribution "$work/distribution.xml" --package-path "$work" --resources "$work/resources" \
    ${sign[@]+"${sign[@]}"} "$pkg"
echo "package: $pkg"
