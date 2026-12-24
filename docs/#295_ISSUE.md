# Issue #295: A restore of a wrong or damaged file deletes all words of the user

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/295
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since the first version with this restore: Android since 5.0.6 at the latest, iOS since its first release 6.1.12
- Platforms: Android and iOS
- Last reconciled: 2026-12-24

## Problem statement

"還原資料庫" replaces the live database before it knows if the new file can be used. With the database of another app, a damaged or cut-off database, a very small file or a backup of a newer LIME, all tables, learned words and related words of the user are gone. The same happens if the disk is full or the last step fails, on iOS also at "回復原始設定".

## Reproduction and evidence

- Fill LIME, then restore a ZIP that has the SQLite database of another app under the name `lime.db`. In the real 6.1.38 apps, Android stopped at the next start, and iOS showed `schema mismatch: custom` and an empty list.
- Automatic tests on the code before the repair: the old data was gone for a restore that breaks half way, another app's database, a very small file, a file that is no database, a damaged database and a newer version (Android), and for a wrong checksum, another app's database, an empty database and a failed move (iOS).
- A cut-off ZIP and a ZIP without a database were already refused correctly by 6.1.38.
- On Android, a failed "回復原始設定" was reported as a success. This was found by reading.

## Affected platforms

- Android: yes, also with a crash at each later start.
- iOS: yes. The keyboard often still has its own copy of the words.

## Root cause

- Android: `DBServer.restoreDatabase(String)` calls `restoreFullBackupEntries`, which writes over the live `lime.db`. The only check is `zipContainsLimeDbEntry`, that is, the name in the ZIP.
- iOS: `DBServer.restoreDatabase(srcFilePath:)` removes `lime.db` and then moves the new file with `try?`. `validateRestoreDatabase` checks only if SQLite can read the file and its version, not if the tables of LIME are there. The ZIP library returns the checksum, but does not compare it.
- Android: `restoredToDefault` showed the success text also after an error.

## Fix

- The backup is unpacked beside `lime.db` and checked there: checksum, intact database, tables of LIME, version not newer than the app.
- Then it takes the place of the old file with one rename, so there is always one complete database.
- If a step fails, the old data is unchanged, the temporary files are deleted and the user reads the reason.
- "回復原始設定" uses the same way, and a failed one is no longer called a success.

What stays as it was: the format of the backup, the settings in it, and backups of older versions, which are still accepted.

Commits: `01556a0b`, `57a355c3`, `3cbafb82`, `b69eea39`, `9a41805e`, `8f8519d9`, `b8ea808a`.

## Why no regression test found it

- Android had `testDBServerRestoreDatabaseWithStringPath`, `...WithUri` and `...WithNullUri`. They used only a missing or an empty file, accepted any exception, and never looked at the data after the refusal.
- `testDBServerRestoreDatabaseWithDataIntegrity` (both platforms) used a good backup of LIME itself, swallowed errors and ended with an assertion that is always true, so it can never fail.
- `IntegrationTestBackupRestore.test_5_6_9_BackupRestoreDatabasePair` and iOS `testRestoreDBPublishesEpochSnapshotRefreshesEmojiAndKeyboardFullReplaces` are real tests, but only with a good file.
- There was no test with the database of another app, a damaged or a newer one, or a full disk.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `fault1_restoreThatBreaksHalfWayKeepsTheOldData` | Android | yes, in a run on the code before the repair |
| `fault2_restoreOfDatabaseOfAnotherAppKeepsTheOldData` | Android | yes, in a run on the code before the repair |
| `fault2_restoreOfVerySmallDatabaseKeepsTheOldData` | Android | yes, in a run on the code before the repair |
| `fault2_restoreOfFileThatIsNoDatabaseKeepsTheOldData` | Android | yes, in a run on the code before the repair |
| `fault2_restoreOfDamagedDatabaseKeepsTheOldData` | Android | yes, in a run on the code before the repair |
| `fault4_restoreOfNewerDatabaseVersionIsRefused` | Android | yes, in a run on the code before the repair |
| `fault1_restoreOfCutOffZipKeepsTheOldData` | Android | no, it also passes there (guard for the correct behaviour) |
| `fault2_restoreOfZipWithoutDatabaseKeepsTheOldData` | Android | no, it also passes there (guard for the correct behaviour) |
| `failedResetToTheDefaultKeepsTheOldDataAndIsNoSuccess` | Android | not run there; only concluded from reading the old code |
| `testFault1RestoreWithWrongChecksumKeepsTheOldData` | iOS | yes, in a run on the code before the repair |
| `testFault2RestoreOfDatabaseOfAnotherAppKeepsTheOldData` | iOS | yes, in a run on the code before the repair |
| `testFault2RestoreOfEmptyDatabaseKeepsTheOldData` | iOS | yes, in a run on the code before the repair |
| `testFault2ServerItselfRefusesFileThatIsNoDatabase` | iOS | yes, in a run on the code before the repair |
| `testFault4RestoreOfNewerDatabaseVersionIsRefused` | iOS | yes, in a run on the code before the repair |
| `testFault3RestoreWithFailedMoveKeepsTheOldData` | iOS | yes, in a run on the code before the repair |
| `testFault3ResetToDefaultWithFailedMoveKeepsTheOldData` | iOS | yes, in a run on the code before the repair |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The real apps before and after, with the database of another app and a wrong checksum.
- [x] The real apps with a storage that is full.
- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.
- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.
- [ ] A real power cut during a restore was not tested.

## Known limits

- If the phone stops between the database and the settings of a restore, the database is the new one and the settings are still the old ones.
