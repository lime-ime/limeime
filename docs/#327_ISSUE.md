# Issue #327: iOS refuses backups that older Android versions made

Issue: https://github.com/lime-ime/limeime/issues/327

iOS, found in the code of LIME 6.1.38, since 6.1.12 the unpacking refuses such names; since 6.1.28 also the check before a restore. Repaired with pull request #320, not in a release yet.

## Problem

LIME for Android wrote names with a leading slash into its backups from 2015 to 2025. iOS refuses the whole file because of these names, so a user who changes from Android to iPhone cannot take over the words.

- A run with only this repair taken back showed it: a good database under the name `/databases/lime.db` was refused. A real backup of that time was not tried on an iPhone.

## Root cause

`validateRestoreArchive` in `SetupImController` and the unpacking in `DBServer` throw `unsafeZipEntry` for each name that starts with `/`.

## Fix

- A restore takes the names that every version of LIME gives, with or without the slash.

## Why no test found it

- The test for this case, `IntegrationTestBackupRestore.test_5_6_12_RestoreLegacyAndroidBackupWithLeadingSlashEntries`, exists only on Android.
- iOS `testDBServerRestoresAndroidStylePreferenceFixture` uses a file of a newer Android version, without the slash.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `testRestoreAcceptsTheNamesOfAllVersionsOfLime` | iOS | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] Complete test set on the final code: iOS 1,307 passed, 0 failed, 5 skipped.
- [ ] Restore a backup that was really made by Android 5.0.6 on an iPhone.

## Known limits

- The settings in such an old backup have another format. Only the database is taken over on iOS.
