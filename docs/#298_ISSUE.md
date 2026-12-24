# Issue #298: A failed export gives an empty file, or no message

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/298
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there on Android since 6.0.0 at the latest, on iOS since its first release 6.1.12
- Platforms: Android and iOS
- Last reconciled: 2026-12-24

## Problem statement

If the rows cannot be copied during an export, the user still gets a file on Android, even with a success text, but it has no words. On iOS a failed export of related words gives an empty file, and a failed export of a table gives no message.

Related: [#297](./%23297_ISSUE.md), the empty second export on iOS. The causes are different.

## Reproduction and evidence

- Real 6.1.38 apps with an export that was made to fail by taking the data away: Android showed "完成本機儲存" and gave an empty file; iOS showed no error.
- Automatic tests on the code of 6.1.38 failed on both platforms.

## Affected platforms

- Android: yes.
- iOS: yes.

## Root cause

- Android: `LimeDB.prepareBackup` only logs an error. `DBServer.exportZippedDb` and `exportZippedDbRelated` then pack the blank template.
- iOS: the errors of the copy are dropped with `try?`, and the caller packs the file anyway or returns nothing.

## Fix

- An export with an error or without rows gives no file, also not an empty document at the place that the user chose.
- The user sees a message with the possible reasons.

What stays as it was: good exports and their format.

Commits: `f7075f79`, `53023836`, `c6650ea9`.

## Why no regression test found it

- Android `testDBServerExportImDatabaseWithValidTableName` and `testDBServerExportRelatedDatabase` only looked if a file exists, and accepted an exception.
- `testDBServerExportImDatabaseWithInvalidTableName` accepted both possible results.
- `ShareManagerTest` looked only if the methods exist.
- iOS `testExportLimedbReturnsNilForEmptyTable` is a real test, but only for a table, not for the message.
- Two of our own backup tests exported an empty table without noticing. They were corrected.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `export_thatFailsLeavesNoFileAndSaysSo` | Android | yes, in a run on the code before the repair |
| `ShareManagerTest/aFailedExportLeavesNoEmptyDocument` | Android | yes, in a run with only this repair taken back |
| `testExportThatFailsLeavesNoFile` | iOS | yes, in a run on the code before the repair |

The gate for pull requests runs all of these tests.

## Verification done and still open

- [x] The real apps before and after.
- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.
- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.

## Known limits

- The picture of the failed export shows a forced failure, not one that happened by itself.
