# Issue #304: iOS: a backup right after a restore has the old data

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/304
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.30, when the keyboard began to make the backup
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

On iOS the keyboard makes the backup, because its database has the newest learned words. Directly after a restore, an import or a removal, the keyboard has not taken over the change yet. It still makes the backup, with the old data, and the app reports a success.

Related: [#306](./%23306_ISSUE.md), a keyboard with old data after a restore that was stopped. This report is about a backup right after a good restore.

## Reproduction and evidence

- Automatic test on the code before the repair: a backup right after a restore did not have the restored table.
- A second test showed that a backup was made although the keyboard could not take over the changes.
- The complete steps with the real 6.1.38 app were not repeated for this report.

## Affected platforms

- iOS: yes.
- Android: no. There is only one database.

## Root cause

`processBackupExportRequestIfNeeded` in the keyboard runs before the waiting changes of the app are applied. `requestKeyboardSnapshot` in the app does not ask if the snapshot has the newest changes.

## Fix

- The app publishes its changes before it asks for a backup.
- The keyboard applies the waiting changes first and makes the backup afterwards.
- If it cannot, there is no backup, and the app says so at once.

What stays as it was: the keyboard still makes the backup, so Full Access is still needed.

Commits: `3fb24316`.

## Why no regression test found it

- `TableSyncEngineTest.testBackupExportRequestVacuumHotSnapshotAndWritesReceipt` tested the backup of the keyboard, but without a waiting change of the app.
- `testRealBackupRestoreRoundTripKeepsIMsEnabledOnKeyboard` used the backup function of the app itself, not the one of the keyboard that users get.
- The fault needs two processes and a certain order.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testFault7BackupRightAfterRestoreHasTheRestoredData` | iOS | yes, in a run on the code before the repair |
| `testFault7NoBackupIfTheKeyboardCannotApplyTheChanges` | iOS | yes, in a run on the code before the repair |
| `testFault7TheAppSaysThatTheKeyboardCouldNotMakeTheBackup` | iOS | not run there; only concluded from reading the old code |
| `testFault7TheAppPublishesItsChangesBeforeABackup` | iOS | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.
- [ ] The steps by hand with the real keyboard and the real app.

## Known limits

- A backup on iOS needs Full Access for the keyboard.
