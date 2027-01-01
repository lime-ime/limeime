# Issue #442: The complete Android test run cannot build LIME 7

Issue: https://github.com/lime-ime/limeime/issues/442

## Current status

Changed on `lime7`, not yet run in the cloud. The workflow on `master` is unchanged.

## Problem statement

The workflow "Complete Android tests" stops in its build job when it tests a LIME 7 commit: `native/lime-core is empty`. No test runs.

## Affected platforms

Android, cloud test run only. The apps are not affected.

## Root cause

LIME 7 builds lime-core and lime.db with the language model from the submodule `native/lime-core`. The build job did not check out the submodule and did not install the Rust and NDK tools.

## Fix

The build job of `.github/workflows/android-full-tests.yml` now has the steps of "Build LIME 7 Android" that the build needs:

- The tested commit is checked out with its submodules. lime-core is public, so no secret is needed.
- The Cargo cache is restored (never saved), and the missing Rust targets and the NDK are installed.
- `makeLimeDatabase` runs in the download step, which may be repeated. It uses `scripts/phone_database.py`, as every build of LIME 7 does. There is no test-only database.
- `scripts/test_phone_database.py` runs, and the `lime.db` inside the tested app is checked with `phone_database.py --check`.
- The time limit of the build job is 60 minutes.

Start it with `gh workflow run android-full-tests.yml --ref lime7 -f ref=<commit>`.

An old time value for a removed class was also taken out of `scripts/android_full_tests.txt`.

## What stays unchanged

The tested app is the debug build with the ID `org.limeime`. The ID, name, version code and signing of the nightly are not used. The table branch `lime7` is already set for every build in `build.gradle`. The emulator jobs and the totals job take the built apps and the Java sources only, so they need no submodule. The artifact names are the same. No test is skipped, filtered or excluded.

## Why no test found it

The workflow was written for a build without lime-core and was not run on a LIME 7 commit before.

## Which check finds it now

The build job itself, and the check of the database in the app.

## Results

| Check | Result |
|---|---|
| `python3 scripts/test_android_full_tests.py` | 14 tests pass |
| `android_full_tests.py plan --jobs 4` on the `lime7` sources | 1499 device tests and 75 unit tests are listed |
| Cloud run | not run yet |

## Open points

The totals job counts a skipped test that is not in the list as a failure. From reading the sources, these three are expected to be skipped, and they were not added to the list:

- `DataSafetyTest/fault14_importOfDefaultRelatedKeepsLearnedPairs`: it is for LIME 6 only.
- `LdModelTest/theModelDecidesBetweenEqualRowsOfAPhrase`: it needs `phonetic.db` placed on the device first.
- `LdModelTest/aRealDatabaseOfLime6KeepsAllLearning`: it needs `user-6138.db` placed on the device first.

The Cargo cache will probably not be found, so lime-core is compiled from its sources.
