# Issue #293: An imported table is missing until the keyboard opens again ("database is locked")

Issue: https://github.com/lime-ime/limeime/issues/293

## Current status

The repair was merged with pull request #276. It is not in a release yet. #209 (closed) had another cause, although its message was the same.

## Problem statement

After an import the keyboard copies the new table into its own database. If another part of the keyboard writes at the same time, the copy ends at once with "database is locked". The new table is then missing in the keyboard until it opens again. Nothing is lost: the table in the app is complete.

## Reproduction and evidence

- Our keyboard tests empty the related words of the keyboard before they start. The keyboard then fills them again at its start, exactly while it copies the table. About 17 of 17 such runs failed before the repair.
- The normal steps in the app (clear the related words, open the keyboard, import a table, end the app, open the keyboard) did not cause it on an iOS 27.2 simulator, because the keyboard fills the words again within a second.
- So a user meets it only if iOS ends the keyboard in that second. We have no report of this case.

## Affected platforms

iOS, LIME 6.1.38. The released code (`1ec43469`) failed in the same way. Android has one common database for the app and the keyboard and does not copy.

## Root cause

`SyncConnection.swift` started its transactions in the default way of SQLite: reading first, writing later. If another connection writes in between, SQLite ends such a transaction at once. The waiting time (`busy_timeout`) does not help there. The keyboard has this copy since the two databases were separated (f7df2ae7, 6.1.28).

## Fix

The transactions of the synchronization take the write lock at their start, so they wait up to five seconds. Opening the synchronization only reads and never waits (c60477b0). Learning and searching are unchanged.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **The fault needs two writers at the same time.** No test had a second connection that writes during `scanAndApply`.
- **It was tested only in part.** `SyncMetaStoreTest/testSyncConnectionSetsItsOwnBusyTimeout` checked that the waiting time was set. It was set, but it has no effect for this kind of transaction. The test did not wait for a real lock.
- `TableSyncEngineTest/testScanAndApplyImportsChangedTableFromPublishedCold` tested the copy with one connection only.

## Regression tests now

iOS `TableSyncEngineTest/testScanAndApplyWaitsForAnotherWriterOfHot` holds the lock with a second connection. It failed without the repair and passes with it. Each keyboard test that imports a table also meets this case.

They run in the LDQP gate on GitHub for pull requests. The iOS half has not finished on GitHub yet.

## Verification done and still open

Confirmed:

- The fault: the keyboard tests met it on the released code too.
- The repair: a test with a second writer fails without it and passes with it on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- Steps with which a user can cause it. The normal steps did not.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

If another write takes longer than five seconds, the keyboard keeps its old table without a message and copies again when it opens the next time.
