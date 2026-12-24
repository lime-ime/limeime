# Issue #294: 倉頡五代, 速成 and 筆順五碼 read the full table for each search

Issue: https://github.com/lime-ime/limeime/issues/294

## Current status

The repair comes in the same pull request as this report. It is not in a release yet. Its tests are written but have not run yet.

## Problem statement

Three input methods read all rows of their table for each search. The candidates are right, but the search takes longer and uses more power. All other tables have an index.

## Reproduction and evidence

Measured on a Mac with the released tables, mean time of one search:

| Table | Without index | With index |
|---|---|---|
| cj5 (倉頡五代) | 3.94 ms | 0.08 ms |
| ecj (速成) | 1.25 ms | 0.12 ms |
| wb (筆順五碼) | 3.59 ms | 0.18 ms |

A phone is slower than that. We did not measure on a phone. 12,120 searches gave the same candidates in the same order with and without the index. Creating it takes 5 to 14 ms.

## Affected platforms

Android and iOS, LIME 6.1.38. On iOS also other tables, for example 注音, if the keyboard had to make its own copy again.

## Root cause

- The database that is shipped with LIME (`lime.db`, the same file for both platforms) has an index on `code` for each table except `cj5`, `ecj` and `wb`. The import fills these tables and does not look for an index.
- iOS: `ensureMappingTable` in `LimeDB.swift` and the copy in `TableSyncEngine.swift` create a table without any index.

## Fix

- The missing index is created after an import or download, after a restore, and in the background when the LIME app starts (b0455010).
- It is created after the import is saved, in a step of its own (26dcfd8b). If the storage has room for the words, but not for the index, the import stays and only the index is missing.
- On iOS the keyboard creates it when it takes over a change from the app, never only because it opens.
- The shipped database is unchanged. The order of the candidates is unchanged, because each search ends its order with the row number.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **It was tested only for one table.** `LimeDB105IntegrationTest` (Android) checks that the index `cj4_idx_code` exists. The same check for all tables would have found the three.
- **The measurements used other tables.** Android `PerformanceTest` uses 注音 and 大易. iOS `EngineLatencyBenchmark` uses 倉頡, 行列, 注音 and 大易. All of these have an index.
- **They have no limit on iOS.** The benchmark prints times and does not fail when they are bad.
- The result of the search is right, so no test of the candidates can fail.

## Regression tests now

- Android `LimeDBTest/missingCodeIndexesAreCreatedByTheApp`, `importCreatesMissingCodeIndex` and `importStaysWithoutRoomForTheIndex`.
- iOS `LimeDBTest/testCodeIndexIsCreatedByImportAndByTheApp` and `testImportStaysWithoutRoomForTheIndex`, `TableSyncEngineTest/testScanAndApplyCreatesMissingCodeIndexes` and `testScanAndApplyKeepsTheTableWithoutItsIndex`.

**They have not run yet**, neither on the old code nor on the new. They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- The three tables have no index: read in the shipped database.
- The times and the equal order of 12,120 searches: measured with a script on a Mac.

Still needs a test:

- All seven new tests. They have not run yet, neither on the old nor on the new code.
- The time on a phone.
- A full storage in the iOS keyboard. Its test uses another error, because it cannot limit the storage of that connection.

## Known limits

- Android: only updating is not enough. The index comes when the LIME app is opened once or a table is imported.
- iOS: the keyboard gets it with the next change that it takes over from the app, for example an import, or after a restore.
