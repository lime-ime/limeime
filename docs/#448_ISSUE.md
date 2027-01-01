# Issue 448: the cloud package script refuses a correctly signed app

- Issue: https://github.com/lime-ime/limeime/issues/448
- Branch: `lime7`

## Problem

The first Xcode Cloud run of the macOS package, on commit 527cead6, stopped in `ci_post_xcodebuild.sh` with
"LIME.app is not signed with a Developer ID Application certificate". No package was made.

## Cause

The script ran `codesign -dvv "$app" 2>&1 | grep -q ...` under `set -o pipefail`. `grep -q` exits at the first
match, `codesign` gets a broken pipe, and the pipeline fails. On a Mac this check failed 30 of 30 times on apps
that are signed with Developer ID.

## Fix

Commit d36c3fb1: the script reads the whole output of `codesign` first and prints the authority lines.

## Verification

The changed lines passed 30 of 30 times on a Developer ID app and refused an app without Developer ID. The second
cloud run, on d36c3fb1, signed, notarized, stapled and validated `LIME-7.0.2-2.pkg`.

## Why no test found it

The script runs only in Xcode Cloud after a signed archive, and this was its first run. The cloud run is the test.
