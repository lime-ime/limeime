#!/bin/sh
# Xcode Cloud, after the clone, for the Mac project. See docs/LIME_MACOS_INSTALLER.md.
set -eu

cd "$(dirname "$0")"
. ./secrets.sh
cd ../..

# Fail before the long build.
if [ "${CI_XCODEBUILD_ACTION:-}" = archive ]; then
    require_secrets $archive_secrets
fi

if ! command -v rustup >/dev/null 2>&1; then
    brew install rustup
    PATH="$(brew --prefix rustup)/bin:$PATH"
    export PATH
fi
# The version of scripts/build_lime_core.py.
rustup toolchain install 1.100.1 --profile minimal --target aarch64-apple-darwin --target x86_64-apple-darwin
git submodule update --init native/lime-core

# The developer team: CI_TEAM_ID of Xcode Cloud, or the variable LIME_DEVELOPMENT_TEAM instead of it.
# A file of the clone reaches xcodebuild; an export does not.
team=${LIME_DEVELOPMENT_TEAM:-${CI_TEAM_ID:-}}
if [ -n "$team" ]; then
    printf 'DEVELOPMENT_TEAM = %s\n' "$team" > LimeIME-macOS/Local.xcconfig
fi

# lime.db with the language model, made as for the iPhone.
/usr/bin/python3 scripts/phone_database.py
