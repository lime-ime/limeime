#!/bin/bash
# Xcode Cloud, after xcodebuild: the signed, notarized .pkg of the macOS archive, in a draft GitHub prerelease.
# See docs/LIME_MACOS_INSTALLER.md. Never add `set -x`: it would print secrets.
set -euo pipefail

[[ "${CI_XCODEBUILD_ACTION:-}" == archive && "${CI_PRODUCT_PLATFORM:-}" == macOS && "${CI_XCODE_SCHEME:-}" == LIME-macOS ]] || exit 0
# The build failed and has its own message.
[[ "${CI_XCODEBUILD_EXIT_CODE:-0}" == 0 ]] || exit 0

cd "$(dirname "$0")"
. ./secrets.sh
# Xcode Cloud promises only this folder to the scripts. build_macos_pkg.sh and postinstall here are symbolic links.
scripts=$PWD
require_secrets $archive_secrets

path=${CI_DEVELOPER_ID_SIGNED_APP_PATH:-}
if [[ -z "$path" || ! -d "$path" ]]; then
    echo "error: CI_DEVELOPER_ID_SIGNED_APP_PATH is empty. The workflow needs the Notarize post-action and Developer ID signing." >&2
    exit 1
fi
app=$path
if [[ "$app" != *.app ]]; then app=$(find "$path" -maxdepth 3 -type d -name LIME.app -print -quit); fi
[[ -n "$app" ]] || { echo "error: no LIME.app in CI_DEVELOPER_ID_SIGNED_APP_PATH" >&2; exit 1; }
codesign --verify --strict --all-architectures "$app"
# Read all of codesign first: under pipefail, `codesign | grep -q` fails when grep stops at the first match.
signature=$(codesign -dvv "$app" 2>&1)
grep -E '^(Authority|Signature)=' <<<"$signature" || echo "codesign shows no authority"
grep '^Authority=Developer ID Application:' <<<"$signature" >/dev/null ||
    { echo "error: LIME.app is not signed with a Developer ID Application certificate" >&2; exit 1; }

umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/lime-release.XXXXXX")
keychain=$work/installer.keychain-db
keychains=()
while IFS= read -r line; do
    line=${line#*\"}
    keychains+=("${line%\"*}")
done < <(security list-keychains -d user)
cleanup() {
    security list-keychains -d user -s ${keychains[@]+"${keychains[@]}"} || true
    security delete-keychain "$keychain" 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

decode() {
    printenv "$1" | base64 --decode > "$2" || { echo "error: $1 is not valid base64" >&2; exit 1; }
}
decode LIME_INSTALLER_P12_BASE64 "$work/installer.p12"
decode LIME_NOTARY_KEY_BASE64 "$work/notary.p8"

password=$(uuidgen)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/installer.p12" -k "$keychain" -P "$LIME_INSTALLER_P12_PASSWORD" -T /usr/bin/pkgbuild -T /usr/bin/productsign ||
    { echo "error: cannot import LIME_INSTALLER_P12_BASE64 with LIME_INSTALLER_P12_PASSWORD" >&2; exit 1; }
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" ${keychains[@]+"${keychains[@]}"}
identity=$(security find-identity -v "$keychain" | sed -n 's/.*"\(Developer ID Installer: [^"]*\)".*/\1/p' | head -n 1)
[[ -n "$identity" ]] || { echo "error: LIME_INSTALLER_P12_BASE64 has no valid Developer ID Installer identity" >&2; exit 1; }

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist").$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
number=${CI_BUILD_NUMBER:?}
name=LIME-$version-$number.pkg
pkg=$work/$name
mkdir "$work/scripts"
cp "$scripts/postinstall" "$work/scripts/postinstall"
chmod 755 "$work/scripts/postinstall"
"$scripts/build_macos_pkg.sh" --scripts "$work/scripts" --app "$app" --out "$pkg" --sign "$identity" --keychain "$keychain"
pkgutil --check-signature "$pkg"

notary=(--key "$work/notary.p8" --key-id "$LIME_NOTARY_KEY_ID" --issuer "$LIME_NOTARY_ISSUER_ID")
xcrun notarytool submit "$pkg" "${notary[@]}" --wait --timeout 45m --output-format json > "$work/notary.json" || true
status=$(plutil -extract status raw "$work/notary.json" 2>/dev/null) || status=unknown
if [[ "$status" != Accepted ]]; then
    echo "error: notarization status: $status" >&2
    if id=$(plutil -extract id raw "$work/notary.json" 2>/dev/null); then
        xcrun notarytool log "$id" "${notary[@]}" || true
    fi
    exit 1
fi
xcrun stapler staple "$pkg"
xcrun stapler validate "$pkg"
spctl --assess --type install --verbose "$pkg"

# A draft prerelease. A person publishes it.
repository=${LIME_RELEASE_REPOSITORY:-lime-ime/limeime}
printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$LIME_RELEASE_TOKEN" > "$work/header"
/usr/bin/python3 -I -c 'import json, sys
tag, commit = sys.argv[1:]
body = {"tag_name": tag, "name": tag, "draft": True, "prerelease": True}
if commit:
    body["target_commitish"] = commit
print(json.dumps(body))' "lime7-macos-$version-$number" "${CI_COMMIT:-}" > "$work/release.json"
curl --fail-with-body --silent --show-error -H "@$work/header" --data-binary "@$work/release.json" \
    -o "$work/created.json" "https://api.github.com/repos/$repository/releases" ||
    { echo "error: cannot create the draft release. Check LIME_RELEASE_TOKEN." >&2; cat "$work/created.json" >&2 || true; exit 1; }
id=$(plutil -extract id raw "$work/created.json")
curl --fail-with-body --silent --show-error -H "@$work/header" -H 'Content-Type: application/octet-stream' \
    --data-binary "@$pkg" -o "$work/asset.json" "https://uploads.github.com/repos/$repository/releases/$id/assets?name=$name" ||
    { echo "error: cannot upload $name" >&2; cat "$work/asset.json" >&2 || true; exit 1; }
echo "uploaded $name to the draft release $(plutil -extract html_url raw "$work/created.json")"
