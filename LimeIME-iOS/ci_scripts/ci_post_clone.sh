#!/bin/sh
set -eu

cd "$(dirname "$0")/../.."

# LIME 6 branches do not build a Rust core.
[ -f scripts/build_lime_core.py ] || exit 0

/bin/sh LimeIME-iOS/ci_scripts/nightly_label.sh

if ! command -v rustup >/dev/null 2>&1; then
    brew install rustup
    export PATH="$(brew --prefix rustup)/bin:$PATH"
fi

# Use the same toolchain pin and targets as the GitHub iOS gate.
setup=$(mktemp)
trap 'rm -f "$setup"' EXIT
/usr/bin/python3 scripts/build_lime_core.py tools ios > "$setup"
/bin/sh -ex "$setup"
/usr/bin/python3 scripts/build_lime_core.py tools ios > "$setup"
if [ -s "$setup" ]; then
    printf '%s\n' 'error: lime-core: Rust toolchain is still incomplete' >&2
    exit 1
fi

# The lime.db with the language model, in LimeIME-iOS/Model. Version.xcconfig gives this folder to every build of the
# workflow, because a variable exported here does not reach xcodebuild.
/usr/bin/python3 scripts/phone_database.py
