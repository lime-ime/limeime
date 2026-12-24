# Issue #306: iOS: a restore does not reach the keyboard

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/306
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: wrong or lost data, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.30 for the version with two databases that the release has now
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

After a restore the app has to hand the database over to the keyboard. If LIME stops or the disk is full before that, the app shows the restored data and the keyboard keeps the old data for good. A backup made afterwards has the old data too. A backup with other columns was put in place and then reported as failed.

Related: [#304](./%23304_ISSUE.md), a backup with old data right after a restore, and [#86](https://github.com/lime-ime/limeime/issues/86), an older restore problem on iOS. It is not confirmed that #86 is the same fault.

## Reproduction and evidence

- Automatic tests without the repair: a stopped restore was not published at the next start, and a backup with other columns did not reach the keyboard.
- Real app 6.1.38 with real Android backups: a new one and one from a database that was updated from 5.0.6 were both restored, also for the keyboard. Only a made-up backup with one more column failed: the app had the new words, the keyboard the old ones. With the repair all three work.
- Real app with the repair on a full disk: the message says that the keyboard does not have the data yet.

## Affected platforms

- iOS: yes.
- Android: no. There is only one database.

## Root cause

The new mark of the database (`replaceEpochUUID`) and the publication come after the file is in place. Nothing repeats them at the next start. The publication also expects the exact columns of the present version.

## Fix

- The restored file gets its mark before it is put in place.
- Each start of the app, each change to the background and each backup publishes a database that is still waiting.
- Backups with other columns are brought to the present form first.
- A failure to publish has its own message.

What stays as it was: the way in which the keyboard takes over a database.

Commits: `1b42b450`.

## Why no regression test found it

- `TableSyncEngineTest.testRestoreFreshEpochFullReplacesHotWithBackupIMs` and `SetupImControllerTest.testRestoreDBPublishesEpochSnapshotRefreshesEmojiAndKeyboardFullReplaces` test a restore that works from beginning to end.
- `testInterruptedBaselinePublicationRepublishesMarkedSnapshot` tests a stop after the mark was written, but not before.
- No test used a backup with other columns.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testRestoreThatWasStoppedIsPublishedAtTheNextStart` | iOS | yes, in a run with only this repair taken back |
| `testRestoreOfABackupWithOtherColumnsReachesTheKeyboard` | iOS | yes, in a run with only this repair taken back |
| `testRestoreThatCannotBePublishedSaysSoAndIsPublishedLater` | iOS | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The real app with a full disk after the repair.
- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.
- [ ] Stop the real app in the middle of a restore.

## Known limits

- Until the app is opened again, the keyboard keeps the old words.
