# Issue #303: Android: learned score and supplied number change places in related words from iOS

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/303
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: wrong or lost data, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 5.0.5 at the latest for files with another column order
- Platforms: Android
- Last reconciled: 2026-12-24

## Problem statement

The related table has a supplied number and a learned score. iOS and some old Android databases store these two columns in another order. The import and the export copy by position, so the two values change places without any message.

## Reproduction and evidence

- A pair with learned score 5 and supplied number 100 in a file from iOS has 100 and 5 after the import on Android. This was seen in an automatic test on the code before the repair.
- The export of an Android database with the other column order has the same fault in the other direction (automatic test).

## Affected platforms

- Android: yes, for files from iOS and for databases that were upgraded in 2015.
- iOS: the same copy by position was there, but its import of related words could not be used.

## Root cause

`LimeDB` used `insert into related select * from sourceDB.related`. The order is `score, basescore` in new Android databases and `basescore, score` on iOS and in old upgraded databases.

## Fix

- Imports and exports copy each column by its name and accept both spellings.
- The description of the file format now says that the order is not fixed.

What stays as it was: the files themselves. Files exported by older versions are read correctly.

Commits: `681e6e38`, `0a50726d`.

## Why no regression test found it

- `testDBServerExportZippedDbRelatedAndImportWithDataConsistency` exported and imported on the same platform. So both sides had the same order, and the scores were not compared.
- There was no test with a file of the other platform.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `fault8_importOfRelatedFromIosKeepsBothScoresApart` | Android | yes, in a run on the code before the repair |
| `fault8_exportFromDatabaseWithIosColumnOrderKeepsTheValues` | Android | yes, in a run on the code before the repair |
| `testRestoreOfOldBackupsKeepsBothScores` | iOS | no, it also passes there (guard for the correct behaviour) |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.

## Known limits

- Values that an earlier import already exchanged cannot be recognized and stay as they are.
