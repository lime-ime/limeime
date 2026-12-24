# Issue #308: iOS: an import accepts a damaged table

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/308
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: wrong or lost data, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, the first iOS release
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

iOS refuses a file without the right table, but it accepts a damaged one as long as some words can be read. The table of the user is then replaced by an incomplete one, without a message.

## Reproduction and evidence

- Automatic test on the code before the repair: a ZIP with one wrong byte and so a wrong checksum was imported, and the table of the user was replaced.
- A damaged database page inside a correct ZIP was only tested after the repair.

## Affected platforms

- iOS: yes.
- Android: it compares the checksum, but had its own, larger fault with wrong files ([#296](./%23296_ISSUE.md)).

## Root cause

The ZIP library returns the checksum and leaves the comparison to the app, which did not do it. The import also never asked SQLite if the file is intact.

## Fix

- A wrong checksum ends the import.
- The database in the file is checked completely before the old table is touched.

What stays as it was: good files.

Commits: `c9652459`, `3cbafb82`.

## Why no regression test found it

- `testAsyncImportDBFileImportsZippedLimedb` and `...AndroidShapeZippedLimedb` use only good files.
- `LimeDBTest.testLimeDBImportBackupWithInvalidFile` uses a file that does not exist.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testFault5RefusedImportKeepsTheOldTable` | iOS | yes, in a run on the code before the repair |
| `testFault5DamagedTableThatStillHasWordsIsRefused` | iOS | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.

## Known limits

- Damage that leaves a correct checksum and an intact database, for example a table that was already incomplete when it was exported, cannot be recognized.
