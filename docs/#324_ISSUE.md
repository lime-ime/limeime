# Issue #324: LIME stays broken after an earlier restore of a wrong file

Issue: https://github.com/lime-ime/limeime/issues/324

Android and iOS, in LIME 6.1.38, since a wrong file can be restored. Repaired with pull request #320, not in a release yet.

## Problem

A repaired restore does not help a phone on which 6.1.38 already put the database of another app in place. Android stops at every start. On iOS the app has no tables, while the keyboard usually still has the words, and a later publication of the empty tables can delete those too.

- Android: a database broken by the restore of 6.1.38 still made LIME stop at each start with the version that only had the repaired restore. This was tried.
- iOS: 6.1.38 marks the wrong database as restored and then fails to publish it with `schema mismatch: custom`. So the last snapshot for the keyboard still has the words. This was seen in the app and read in the code.

## Root cause

- Android: `LimeSQLiteOpenHelper` starts the upgrade of the database, which stops because the tables of LIME are missing. Nothing catches this, so it happens again at every start.
- iOS: the app opens the wrong database, adds empty tables and would publish them to the keyboard at a later start.

## Fix

- At each start LIME looks for the tables that every version of LIME had, with the same check as in a restore.
- Android moves the wrong file to `no_backup/lime.db.foreign`, starts with the default database and says so. The notice is written before the file is moved.
- iOS puts its last snapshot back before anything is published, keeps the wrong file as `lime.db.foreign` and shows one message.
- If iOS cannot do this yet, for example because the storage is full, the database stays closed, the list says why, and nothing is published.

Not changed: a real database of LIME, also an old or a locked one, is never touched.

## Why no test found it

- There was no test for it on either platform. All tests started from an intact database of LIME.
- The wrong restore itself was not tested, so nobody saw what it leaves behind.
- It needs two versions one after the other: the old one breaks the data, the new one has to start with it. No test did this.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `foreignLiveDatabaseIsKeptAndLimeStarts` | Android | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `oldDatabaseOfLimeIsNeverSetAside` | Android | no, it also passes there (guard for the correct behaviour) | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `lockedDatabaseIsNeverSetAside` | Android | no, it also passes there (guard for the correct behaviour) | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `onlyOneOfTwoStartsSetsTheForeignDatabaseAside` | Android | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `foreignDatabaseOnAFullStorageIsKeptAndLimeStartsLater` | Android | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `noticeComesBeforeTheFileIsMoved` | Android | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testDatabaseOfAnotherAppFromAnOldRestoreIsSetAsideAndTheWordsComeBack` | iOS | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testOldDatabaseOfLimeIsNeverSetAside` | iOS | no, it also passes there (guard for the correct behaviour) | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testDatabaseOfAnotherAppWaitsForTheKeyboard` | iOS | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testFullStorageKeepsEverythingAndTheWordsComeBackLater` | iOS | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testDamagedSnapshotIsNotReplacedByTheEmptyTablesUntilTheUserRestores` | iOS | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testUserSeesOnceThatTheOldDataIsBack` | iOS | not run there | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] The real apps: 6.1.38 restored a wrong file, then the update started. Without this repair Android stopped at each start, and on iOS the list stayed empty and the words for the keyboard went from 2 to 0. With it, Android starts and says why, and iOS has both words again.
- [x] The new tests on the state before this repair: 4 of Android and 8 of iOS failed as expected, the 3 guards passed.
- [x] Complete test set on the final code: Android 1,347 passed, 0 failed, 8 not run.
- [x] Complete test set on the final code: iOS 1,307 passed, 0 failed, 5 skipped.

## Known limits

- Android cannot bring the words back, because 6.1.38 overwrote them.
- iOS: if the user changed the name, the version, the keyboard or the switch of an input method after the wrong restore, 6.1.38 published the wrong database. Then the words are gone there too.
- iOS: input methods and words that were added after the wrong restore have to be added again. They stay in the kept file.
- iOS: if the last copy for the keyboard is damaged too, the list asks the user to restore a backup or the default database. Both replace the words that only the keyboard still has, and LIME cannot make a backup of them first, because its own database stays closed. This is very rare.
