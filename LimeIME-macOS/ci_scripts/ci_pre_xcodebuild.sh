#!/bin/sh
# Xcode Cloud, before xcodebuild: the build number of Xcode Cloud becomes CFBundleVersion of the macOS archive.
# Before the build, so before signing. See docs/LIME_MACOS_INSTALLER.md.
set -eu

[ "${CI_XCODEBUILD_ACTION:-}" = archive ] && [ "${CI_XCODE_SCHEME:-}" = LIME-macOS ] || exit 0

cd "$(dirname "$0")/.."
plutil -replace CFBundleVersion -string "${CI_BUILD_NUMBER:?}" Info.plist
echo "CFBundleVersion: $CI_BUILD_NUMBER"
# Every package of this archive is a nightly (ci_post_xcodebuild.sh), so the app says so before its version.
plutil -replace LIMENightly -bool YES Info.plist
