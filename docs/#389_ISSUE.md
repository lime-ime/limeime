# Issue #389: After a restore the iPhone keyboard can take over the data twice at the same time

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/389
- State: **confirmed defect; repaired, not merged and not in a release yet**
- Repair: commit `42605d84`
- Classification: learned words. A pick in a very short time after a restore can be lost. The restored data itself is right.
- Affected release: LIME 6.1.38. It is not a regression after 6.1.38.
- Platforms: iPhone and iPad (one code). Android was not examined.
- Related: #306 and #337, the keyboard after a restore
- Last reconciled: 2026-12-26

## Problem statement

After a restore the keyboard replaces its own database with the restored one. Two controllers of the keyboard can do this at the same time. What the user picks between the first and the second replacement is gone, and a replacement can also fail. No user has reported it. It was found in the check of the release build for LIME 6, because the keyboard wrote "disk I/O error" for its own `lime.db` during a restore.

What was seen and what follows only from the code:

| Effect | Seen |
|---|---|
| Two takeovers of one restore | yes, in the test (7 of 60 rounds) and in the app |
| A takeover fails with "disk I/O error" or because the copy exists already | yes, in the test and in the log of the app |
| A pick between the two takeovers is lost | no, only from the code |
| The keyboard keeps the old, deleted file open and writes later picks into it | no, only from the code; also not in the 60 rounds of the test |

A pick that still waits in the keyboard before the restore belongs to the old data. It is dropped on purpose.

## Root cause

After a restore the app opens a hidden text field, so that the keyboard takes over the data at once. If the keyboard is still alive in another app, one process then has two `KeyboardViewController`s. Each has its own queue, and nothing kept their takeovers apart.

- Both used the same temporary file, `lime.db.sync_tmp` (`DBServer.replaceDatabaseFromSnapshot`). One deleted it while the other one checked it.
- Both found that the data is new, so both replaced it. The second one put the snapshot in place again, without what was learned after the first.
- `SharedDatabase.reopenFromDisk` could open the file just before the other controller replaced it, and be the last to store its connection. The number of the file was read after opening, so the check for a replaced file could miss it.

The log also has "API call with NULL database connection pointer". It comes from the preload of candidates, which uses a connection that was just closed. It only reads, and an empty answer is not kept. The repair does not remove this message.

## Fix

- `TableSyncEngine.scanAndApply` and `flushPendingLearning` run one at a time in the process. The check, the replacement and the opening are inside the same lock, so the second takeover finds nothing to do.
- The lock is in memory and is taken only on background queues. It is no file lock, because iOS ends a keyboard that is suspended while it holds one.
- Each temporary copy has a name of its own.
- The number of the file is read before opening. If another process replaces the file at that moment, the keyboard opens it again.
- A controller that had nothing to take over still loads the new list of input methods. `SharedDatabase.contentNumber` tells it that another one has changed the data.
- Two controllers that start at the same time no longer both create the first database.

## Checked by hand

Simulator with iOS 18.1, iPhone 16 Pro, release builds. The keyboard was alive in another app, and in three of each five restores a pick was waiting in it. All tables of the app and of the keyboard were compared with the backup.

| | Before (10 restores) | After (5 restores) |
|---|---|---|
| Data of the app and of the keyboard as in the backup | 10 of 10 | 5 of 5 |
| `integrity_check` of both files | ok | ok |
| "disk I/O error" in the log | in every restore | none |
| The open file is the present file, and a pick after the restore is in it | 5 of 5 (not checked in the first 5) | 5 of 5 |
| Crash | none | none |

The released 6.1.38 writes the same messages at a restore.

## Regression tests now

In `DataSafetyTest`:

| Test | Code before the repair | With the repair |
|---|---|---|
| `testTwoTakeoversAtTheSameTime`, 60 rounds | red: 30 of 120 takeovers failed, 7 rounds took over twice | green |
| `testEveryControllerSeesATakeoverOfAnotherOne` | not possible, it uses the new number | green |

In each round the second takeover starts a little later, so that it meets every step of the first. The test also checks that a pick after both takeovers is in the present file. That part did not fail before the repair.

All iPhone tests with the repair, in a new simulator: 1,433 tests, 0 failed, 5 skipped.

## Why no regression test found it

The tests of the takeover used one engine and one takeover at a time. No test let two controllers take over the same restore at the same time.

## Still open

- [ ] `DatabaseFile.checkIntact` can take a read error for damage, because SQLite reports some of them only as text ("unable to get the page"). With the lock this can no longer come from a second controller of the same process, only from a second process.
- [ ] A test on a real iPhone and iPad.
- [ ] The gate on GitHub.
- [ ] Merge.
- [ ] Release.
