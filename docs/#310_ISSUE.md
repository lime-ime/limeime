# Issue #310: iOS: a picked word is not learned while the database is busy

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/310
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: missing message or small loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, the first iOS release
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

If another connection writes at the moment of a pick, the write of the keyboard fails at once. The text is entered, but the pick is not learned. Nobody sees this.

## Reproduction and evidence

- Automatic test without the repair: while another connection wrote for 0.3 seconds, the pick was not learned.
- It was not seen by hand. How often it happens for users is not known.

## Affected platforms

- iOS: yes.
- Android: not affected in this form; app and keyboard use one database.

## Root cause

The connection in `LimeDB` has no waiting time for a busy database, and its transactions take the write lock late. `try? dbQueue.write` hides the error.

## Fix

- A write takes the lock at its beginning and waits up to about one second.
- Opening the database writes only if something is missing. Otherwise a keyboard that opens during a long write would have no input methods. This second point was a consequence of the first repair and was never released.

What stays as it was: the rules for learning and the scores.

Commits: `93f0e031`, `cb6f7f51`.

## Why no regression test found it

- `LimeDBTest.testHotMappingLearningRollsBackWhenOutboxUpsertFails` tests an error inside the write, not a busy database.
- `TableSyncEngineTest.testFlushLockContentionLeavesOutboxUnacknowledged` tests a busy database when words are handed over, not at a pick.
- The fault needs two connections at the same moment.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testFault11PickIsLearnedWhileAnotherConnectionWritesForAMoment` | iOS | yes, in a run with only this repair taken back |
| `testFault11KeyboardOpensWhileAnotherConnectionWritesForALongTime` | iOS | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.

## Known limits

- A pick is still lost if the other connection writes for longer than about one second.
