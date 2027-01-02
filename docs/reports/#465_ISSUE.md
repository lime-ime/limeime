# #465 LIME 7 Android nightly: signing fails for the version 7.0.1

## Problem
The workflow "Build LIME 7 Android" failed in the step "Sign the APK" (run 53166264205).

## Cause
The version name on `lime7` changed to `7.0.1`. The signing script on `master` accepted only a version with a leading `v`.

## Repair
The script accepts the version with or without `v` (`master`, commit aaaa2462).

## Why no test found it
No check runs the signing script before a nightly. The version form changed after the last successful run.

## Verification
Run 53218257730 signed the 7.0.1 APK and passed its checks.
