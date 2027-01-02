#!/bin/sh
# Xcode Cloud, after the clone: the iPhone nightly is the workflow "LIME 7 Internal TestFlight" or "Default" on
# branch lime7. Its app says "(nightly build) " before the version. A store build is made from master or a tag. Do
# not build the release candidate from lime7 with one of these two workflows.
set -eu

case ${CI_WORKFLOW:-} in Default|"LIME 7 Internal TestFlight") ;; *) exit 0 ;; esac
[ "${CI_BRANCH:-}" = lime7 ] || exit 0

plutil -replace LIMENightly -bool YES "$(dirname "$0")/../LimeSettings/Info.plist"
echo "nightly build: LIMENightly"
