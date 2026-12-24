# Issue #305: iOS: a backup has an old list of the input methods

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/305
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: wrong or lost data, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.30, when the keyboard began to make the backup
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

The backup of iOS comes from the keyboard. Its words are the newest, but its list of input methods is only a copy. The app owns this list. So names, layouts or complete input methods can be old or missing after a restore.

## Reproduction and evidence

- Automatic test on the code before the repair: the app had a new name for the input method, the backup had the old one.

## Affected platforms

- iOS: yes.
- Android: no. There is only one database.

## Root cause

The backup file is the snapshot of the keyboard database, with the table `im` of the keyboard. Nothing put the list of the app into it.

## Fix

- The app writes its own list of input methods into the finished backup. The words still come from the keyboard.

What stays as it was: the format of the backup.

Commits: `9339c5fc`.

## Why no regression test found it

- `testBackupExportRequestVacuumHotSnapshotAndWritesReceipt` did not look at the list of the input methods.
- `SetupImControllerTest.testBackupDBCreatesFileOrThrows` accepted a file as well as an error.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testFault12BackupHasTheInputMethodsOfTheApp` | iOS | yes, in a run on the code before the repair |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.

## Known limits

- Backups made by older versions keep their old list.
