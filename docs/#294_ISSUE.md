# Issue #294: 倉頡五代, 速成 and 筆順五碼 read the full table for each search

Issue: https://github.com/lime-ime/limeime/issues/294

## Current status

The repair comes in the same pull request as this report. It is not in a release yet. Its tests failed on the old code and pass with the repair, on an Android emulator and on an iPhone simulator. It was not measured on a phone.

## Problem statement

Three input methods read all rows of their table for each search. The candidates are right, but the search takes longer and uses more power. All other tables have an index.

## Reproduction and evidence

Measured with the supplied tables, imported by LIME itself, on an Android 15 emulator and an iOS 18.1 simulator. Both use the processor of a Mac, so a phone can be slower. Each number is the median time of the first search for one input, in milliseconds. Five rounds over the same inputs gave nearly the same numbers.

| Table | Input | Android before | Android after | iOS before | iOS after |
|---|---|---|---|---|---|
| cj5 (倉頡五代) | first key | 2.1 | 0.55 | 1.9 | 0.60 |
| cj5 | full code | 3.0 | 0.18 | 2.9 | 0.23 |
| ecj (速成) | first key | 1.2 | 0.36 | 1.05 | 0.47 |
| ecj | full code | 1.2 | 0.21 | 1.1 | 0.32 |
| wb (筆順五碼) | first key | 3.2 | 2.3 | 3.05 | **3.6** |
| wb | full code | 3.4 | 0.23 | 3.55 | 0.37 |

One number is worse: the first key of 筆順五碼 on iOS, by about 0.6 ms. The table has only five first keys, so one key finds about a fifth of all rows, and then an index does not help. From the second key on, the search is 1.6 to 3.4 ms faster.

**The candidates are the same.** Before and after the repair, LIME searched for every code of the three tables and for every beginning of a code: 35,128 inputs, each with the short and with the full list. A part of the words had learned scores. All 70,256 lists had the same rows in the same order, on Android and on iOS.

**The first start after the update.** With a large database, 31 MB on Android and 24 MB on iOS (these tables, 注音 with phrases, 華象直覺 and 快倉), creating the three indexes took 25 to 27 ms on Android and 17 to 18 ms on iOS, one time and in the background. On Android the first start took 1.0 to 1.7 s with the old and with the new code, three times each, so no difference can be seen. The time of the first start on iOS was not measured.

**The size.** The database grows by about 0.8 MB if all three tables are installed.

## Affected platforms

Android and iOS, LIME 6.1.38. On iOS also other tables, for example 注音, if the keyboard had to make its own copy again.

## Root cause

- The database that is shipped with LIME (`lime.db`, the same file for both platforms) has an index on `code` for each table except `cj5`, `ecj` and `wb`. The import fills these tables and does not look for an index.
- iOS: `ensureMappingTable` in `LimeDB.swift` and the copy in `TableSyncEngine.swift` create a table without any index.

## Fix

- The missing index is created after an import or download, after a restore, and in the background when the LIME app starts (b0455010).
- It is created after the import is saved, in a step of its own (26dcfd8b). If the storage has room for the words, but not for the index, the import stays and only the index is missing.
- On iOS the keyboard creates it when it takes over a change from the app, never only because it opens.
- An error while the index is created is only logged. LIME then works as before, only slower.
- The shipped database is unchanged. The order of the candidates is unchanged, because each search ends its order with the row number.

## Together with the data safety repairs (#320)

#320 changed the import, the restore and the opening of a database. These cases were tried with the real tables on both platforms. "Old code" is the present master without this repair, not the released app 6.1.38. Its shipped database and its database version are the same.

| Case | Result |
|---|---|
| Update from the old code, with its database | Three times on each platform: the first start creates the three indexes, LIME does not crash, and on iOS the number of words in the three tables and the learned scores of cj5 stayed |
| Restore of a backup that the old code made | The words and scores of cj5 are the same as before, and the three indexes are there |
| Import over an installed table with "keep learning" | The learned words stay, and the index is there. On iOS tried through the takeover by the keyboard |
| No room for the index | The database stays complete and the search works without the index. The next try creates it |
| A damaged page in cj5 | Only the index of cj5 is missing. The file stays, and the other tables work and get their index |

The version of the database (105) did not change, because LIME looks for the index itself. So a restored database of any version gets it too.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **It was tested only for one table.** `LimeDB105IntegrationTest` (Android) checks that the index `cj4_idx_code` exists. The same check for all tables would have found the three.
- **The measurements used other tables.** Android `PerformanceTest` uses 注音 and 大易. iOS `EngineLatencyBenchmark` uses 倉頡, 行列, 注音 and 大易. All of these have an index.
- **They have no limit on iOS.** The benchmark prints times and does not fail when they are bad.
- The result of the search is right, so no test of the candidates can fail.

## Regression tests now

- Android `LimeDBTest/missingCodeIndexesAreCreatedByTheApp`, `importCreatesMissingCodeIndex` and `importStaysWithoutRoomForTheIndex`.
- Android `DataSafetyTest/restoreOfAnOldBackupCreatesTheMissingCodeIndexes`.
- iOS `LimeDBTest/testCodeIndexIsCreatedByImportAndByTheApp` and `testImportStaysWithoutRoomForTheIndex`, `TableSyncEngineTest/testScanAndApplyCreatesMissingCodeIndexes` and `testScanAndApplyKeepsTheTableWithoutItsIndex`, `DataSafetyTest/testRestoreOfAnOldBackupCreatesTheMissingCodeIndexes`.

All of them failed on the old code, except `testScanAndApplyKeepsTheTableWithoutItsIndex`. That one is only a guard: the old code creates no index, so nothing can go wrong there. For the old code, `createMissingCodeIndexes` was an empty function, because the tests call it.

The first run of `testCodeIndexIsCreatedByImportAndByTheApp` also found a mistake in the repair: `importDb` in the iOS `LimeDB.swift` did not create the index. The app does not call this function, so no user would have met it. It is corrected.

## Verification done and still open

Confirmed:

- The three tables have no index: read in the shipped database, which is the same file in 6.1.38.
- The times, the equal candidates and the cases above.
- The new tests: old code and repair, on both platforms.
- The complete unit sets with the repair: 59 tests on Android and 1,347 on iOS passed, none failed. On iOS 5 old tests of the suggestions are skipped, as before. On the Android emulator also 720 tests of the ten classes that use the database.

Still open:

- The time on a phone.
- The time of the first start on iOS.
- An update from the released app 6.1.38 itself.
- The complete gate, with the keyboard tests, did not run with this repair.
- A full storage in the iOS keyboard. Its test uses another error, because it cannot limit the storage of that connection.

## Known limits

- Android: only updating is not enough. The index comes when the LIME app is opened once or a table is imported.
- iOS: the keyboard gets it with the next change that it takes over from the app, for example an import, or after a restore.
