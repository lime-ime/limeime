# Issue #329: Android: no message if a chosen file cannot be read

Issue: https://github.com/lime-ime/limeime/issues/329

Android, found in the code of LIME 6.1.38, since 6.1.12 at the latest. Repaired with pull request #320, not in a release yet.

## Problem

If Android cannot read or copy the chosen file, the import page simply does nothing. With a file from another app there is an error text, but then LIME still offers the half copy for the import.

- A run with only this repair taken back showed it: no error text came, and a part of the file stayed.

## Root cause

`ImInstallFragment.saveUriToFile` returns nothing and writes only a log line. `IntentHandler.InputStreamToFile` catches the error, and the caller goes on with the file.

## Fix

- Both ways show an error, delete the partial copy and stop.
- A restore shows its error in Chinese.

Not changed: files that can be read.

## Why no test found it

- There was no test for `saveUriToFile` or for a stream that breaks off.
- `SetupImControllerFlowsTest` looks only if methods exist.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `unreadableFile_importShowsAnError` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `unreadableFile_noPartOfTheFileStays` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `unreadableFile_restoreShowsAnError` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] The real app after the repair with a full storage.
- [x] Complete test set on the final code: Android 1,347 passed, 0 failed, 8 not run.
- [x] Run the tests with only this repair taken back: failed as expected.

## Known limits

- A cloud app that never answers still blocks the import until it answers. Related issue: #85.
