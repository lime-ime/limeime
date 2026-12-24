# Issue #330: Android: a damaged database is deleted without a message

Issue: https://github.com/lime-ime/limeime/issues/330

Android, found in the code of LIME 6.1.38, all versions that we examined. Repaired with pull request #320, not in a release yet.

## Problem

If `lime.db` is damaged or cut off, it is deleted or overwritten, and LIME starts with the default database. The user reads nothing about it, and the words that could still be read from the file are gone.

- Shown in the real app: 300,000 random bytes were put in the place of `lime.db`. LIME 6.1.38 deleted the file at the next start and said nothing. With the repair the file is kept and LIME says what happened.
- An import of a damaged file in the real 6.1.38 app showed the same handler at work: the complete database was deleted.

## Root cause

`LimeSQLiteOpenHelper` uses the default error handler of Android, which deletes a damaged database. It also copies the default database over a file that is missing or smaller than 10,000 bytes.

## Fix

- LIME moves a damaged file to `no_backup/lime.db.damaged` and starts with the default database.
- The first damaged file always stays, because it has the words of the user.
- A message in the settings tells what happened.

Not changed: a new installation, which starts with the default database without a message.

## Why no test found it

- There was no test that starts LIME with a damaged database.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `damagedLiveDatabaseIsKeptAndLimeStarts` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `noticeSaysWhetherTheFileIsDamagedOrOfAnotherApp` | Android | not run there | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] The message in the real app after the repair.
- [x] Complete test set on the final code: Android 1,347 passed, 0 failed, 8 not run.
- [x] Run the first test with only this repair taken back: failed as expected.
- [x] The notice is written before the file is moved: tested.

## Known limits

- LIME does not read the words out of the damaged file. This needs a tool on a computer.
