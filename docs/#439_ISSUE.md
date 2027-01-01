# Issue #439: The LIME 7 Android nightly is a debug build signed with a different key at each run

Issue: https://github.com/lime-ime/limeime/issues/439

## Current status

The workflow change is prepared for `master`. It has not run on GitHub yet.

## Problem statement

The workflow "Build LIME 7 Android" made a debug build of `org.limeime`, signed with the debug key of the runner. Each runner has its own random key.

Expected: a nightly is a release build that a later nightly can update. Actual: it was debuggable, and a later nightly could not be installed over it without removing it first, which deletes its data.

## Affected platforms

Android nightlies of the branch `lime7`.

## Root cause

The workflow ran `:app:assembleDebug` and had no permanent signing key.

## Fix

- The workflow builds `:app:assembleRelease` with R8, all ABIs of lime-core, the language model and the tables of `lime7`.
- The nightly is a separate app with its own ID `org.limeime.nightly` and the name 萊姆輸入法N, in the app list and in the system keyboard list. The workflow sets both for this build only. `lime7` is not changed, and its namespace and class names stay `org.limeime`. The ID is set in one place, `APPLICATION_ID` at the top of the workflow.
- The version label starts with `(nightly build pre-release) `. The version code is 300000000 plus the run number of the workflow.
- Nightlies are signed with their own permanent key, not the release key. Its certificate SHA-256 is `31:D8:8A:1B:94:9A:76:20:BC:DA:EE:B9:DC:2C:A5:74:D0:77:FC:26:1A:06:E6:37:01:9D:5A:66:5C:2E:55:E1`.
- The first job builds the unsigned APK without access to the key. The second job, in the environment `android-nightly`, checks out and runs no code of the built commit. It signs and checks the APK.
- The database format and `lime.db` are unchanged.

## Installing

- The nightly is installed beside the store version (`org.limeime`) and the GitHub APK.
- It has its own data and starts with no learned words. Make a backup in the other LIME and restore it in the nightly to bring them over.
- It does not replace an earlier nightly with the ID `org.limeime`. Remove that one yourself if it is no longer needed. Removing it deletes its learned words, so make a backup in it first.
- A nightly no longer tests the update from LIME 6. That update needs its own test.

## What is different from the previous nightly

- It is not debuggable: no debugger and no `adb run-as`.
- The debug-only long press on the copyright line, which resets the rating card, is not there.
- The rating card opens the Play Store page of the app's own ID. `org.limeime.nightly` has no page. The repair belongs to `lime7`: in `LimeStudio/app/src/main/java/org/limeime/ui/view/SetupFragment.java`, in `openPlayStore()`, replace `String id = activity.getPackageName();` with `String id = "org.limeime";`.

## Why no test found it

The checks of the workflow covered the content of one APK. None checked whether it was debuggable, which permanent key signed it, or whether a later build could update it.

## What checks it now

The workflow fails on any difference in:

- the signing certificate
- the package, version code and version label
- the application label and the label of the keyboard service
- the debuggable flag
- the ABIs, the table address, and the language model in `assets/lime.db`

## Verification done and still open

Confirmed on a Mac, with a small test APK and a throwaway key: the signing and checking steps of the second job.

Still needs a run on GitHub:

- The Gradle release build with the values set by the workflow.
- Signing with the key in the environment.
- Installation on a device, the R8 build at run time, and an update from one nightly to the next.

## Known limits

- The key exists only in the secrets of the environment. If they are lost, a new key is needed, and the installed nightly must be removed before the next one.
- The secret with the key alias is not used, so that the alias is not on a command line. The keystore must hold exactly one key.
- The version code follows the run number of this workflow. Renaming the workflow file restarts the number.
