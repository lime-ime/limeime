#!/bin/bash
# Xcode Cloud, after xcodebuild: the signed, notarized .pkg of the macOS archive, committed to branch lime7.
# A nightly is not a release: no GitHub release, draft or tag.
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
built=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
[[ "$built" == "${CI_BUILD_NUMBER:?}" ]] ||
    { echo "error: CFBundleVersion of LIME.app is $built, not the Xcode Cloud build number $CI_BUILD_NUMBER" >&2; exit 1; }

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
security import "$work/installer.p12" -k "$keychain" -P "$LIME_INSTALLER_P12_PASSWORD" -T /usr/bin/pkgbuild -T /usr/bin/productbuild -T /usr/bin/productsign ||
    { echo "error: cannot import LIME_INSTALLER_P12_BASE64 with LIME_INSTALLER_P12_PASSWORD" >&2; exit 1; }
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" ${keychains[@]+"${keychains[@]}"}
identity=$(security find-identity -v "$keychain" | sed -n 's/.*"\(Developer ID Installer: [^"]*\)".*/\1/p' | head -n 1)
[[ -n "$identity" ]] || { echo "error: LIME_INSTALLER_P12_BASE64 has no valid Developer ID Installer identity" >&2; exit 1; }

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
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

# The package replaces installer/LIME7-macOS.pkg on lime7, through the Git data API: no clone, and the package is
# larger than the contents API reads inline. "[ci skip]" stops Xcode Cloud and GitHub Actions for this commit.
repository=${LIME_RELEASE_REPOSITORY:-lime-ime/limeime}
branch=lime7
target=installer/LIME7-macOS.pkg
source_commit=${CI_COMMIT:?}
sha256=$(shasum -a 256 "$pkg")
sha256=${sha256%% *}
printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$LIME_RELEASE_TOKEN" > "$work/header"

# api METHOD PATH [BODY]: the answer is in $work/answer.json. The token is only in the header file.
api() {
    rm -f "$work/answer.json"
    curl --fail-with-body --silent --show-error --max-time 600 -X "$1" -H "@$work/header" \
        ${3:+--data-binary "@$3"} -o "$work/answer.json" "https://api.github.com/repos/$repository/$2"
}
api_error() {
    echo "error: GitHub API: cannot $1. Check LIME_RELEASE_TOKEN (Contents: read and write)." >&2
    cat "$work/answer.json" >&2 2>/dev/null || true
    exit 1
}
field() {
    plutil -extract "$1" raw "$work/answer.json" || { echo "error: GitHub API: no $1 in the answer" >&2; exit 1; }
}
tip_of_branch() {
    api GET "git/ref/heads/$branch" || api_error "read branch $branch"
    field object.sha
}

/usr/bin/python3 -I -c 'import base64, json, sys
with open(sys.argv[1], "rb") as package:
    content = base64.b64encode(package.read()).decode("ascii")
json.dump({"content": content, "encoding": "base64"}, sys.stdout)' "$pkg" > "$work/blob.json"
api POST git/blobs "$work/blob.json" || api_error "upload the package"
blob=$(field sha)

# Author and committer have the public address of the project. Without them, GitHub takes the address of the owner of the token.
message="LIME 7 macOS nightly $version, build $number

Source commit: $source_commit
SHA-256: $sha256

[ci skip]"
tip=$(tip_of_branch)
for attempt in 1 2 3 4 5; do
    api GET "git/commits/$tip" || api_error "read commit $tip"
    base=$(field tree.sha)
    /usr/bin/python3 -I -c 'import json, sys
base, path, blob = sys.argv[1:]
json.dump({"base_tree": base, "tree": [{"path": path, "mode": "100644", "type": "blob", "sha": blob}]}, sys.stdout)' \
        "$base" "$target" "$blob" > "$work/tree.json"
    api POST git/trees "$work/tree.json" || api_error "create the tree"
    tree=$(field sha)
    /usr/bin/python3 -I -c 'import json, sys
message, tree, parent = sys.argv[1:]
who = {"name": "Jeremy Wu", "email": "limeimetw@gmail.com"}
json.dump({"message": message, "tree": tree, "parents": [parent], "author": who, "committer": who}, sys.stdout)' \
        "$message" "$tree" "$tip" > "$work/commit.json"
    api POST git/commits "$work/commit.json" || api_error "create the commit"
    commit=$(field sha)
    printf '{"sha": "%s", "force": false}\n' "$commit" > "$work/ref.json"
    if api PATCH "git/refs/heads/$branch" "$work/ref.json"; then
        echo "committed $target to $branch: commit $commit, SHA-256 $sha256"
        exit 0
    fi
    # Only a branch that moved is a reason to try again, on its new tip.
    cp "$work/answer.json" "$work/refused.json" 2>/dev/null || true
    new_tip=$(tip_of_branch)
    if [[ "$new_tip" == "$tip" ]]; then
        cp "$work/refused.json" "$work/answer.json" 2>/dev/null || true
        api_error "update branch $branch"
    fi
    echo "$branch moved (attempt $attempt)"
    tip=$new_tip
done
echo "error: $branch moved during every attempt; $target is not committed" >&2
exit 1
