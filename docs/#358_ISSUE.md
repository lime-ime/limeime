# Issue #358: iOS: an import right after the start of LIME shows an error, or the keyboard keeps the old table for a while

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/358
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `f786fff6`, in the point "iOS publishes the database only once at a time". The other points of this commit are other faults.
- Classification: wrong error message, and old data in the keyboard for a while. No data of the user is lost.
- Affected release: LIME 6.1.38, by reading its code. Older releases were not checked.
- Platforms: iOS. On Android the app and the keyboard use the same database, so there is no copy
- Related: [#337](./%23337_ISSUE.md), a keyboard that takes over no new table because the app has an older number. That is another fault, but an older copy that comes last also has a lower number.
- Last reconciled: 2026-12-25

## Problem statement

On iOS, LIME gives the keyboard a copy of its database, the file `cold.limedb`. LIME writes a new copy at its start, when the user leaves it, and after an import, a download, a restore or a change of the list. Nothing kept two of these apart. If two run at the same time:

- The first one reads the copy, and the second one replaces the file. The first one ends with an error. If this is the import, the user sees 「匯入失敗：SQLite error 10: disk I/O error…」, although the table is already in the database of LIME.
- The one that began first ends last and puts its older copy in place. LIME says that the import is complete, but the keyboard has the old table, or no new one, until LIME writes the next copy.
- The same happens with `im.json`, the list of the input methods for the keyboard. A new name can be missing there.
- During a restore, a copy from before the restore can come last. The restored data is in LIME, but the keyboard has the old data for a while.

## When it can happen

This part is from reading the code.

- The long time window is at the first start after an update from 6.1.37 or older. LIME then compares all tables with the copy once, and an import in this time can fail. Later the window is much shorter.
- A realistic case for the old table: the user leaves LIME just when an import ends.
- The next copy is written when the user leaves LIME, when it starts again, or after the next change. So the state ends by itself.
- After the error, a second import works. A downloaded table is not shown as installed before that, because LIME stops before it adds the table to the list.

## Reproduction and evidence

**Seen without a test for it.** In the GitHub run of the keyboard tests for #341, on an iPhone simulator, the real app imported a table right after its start. The log shows for `cold.limedb`: "vnode unlinked while in use", and 0.2 seconds later the import ended with "SQLite error 10: disk I/O error". The app crashed there, but only because the import of the keyboard tests stops the app after an error. A user gets the message. In the run for #323, the copy at the start of LIME failed in the same way.

**Forced by the new tests.** Each test stops the first copy at a fixed step and lets the second one come in between. So the order does not depend on the speed of the computer. Results on the old code, with only the places for the stops added:

| Test in `DataSafetyTest` | Result on the old code |
|---|---|
| `testImportWorksWhileTheFirstStartAfterAnUpdateCompares` | the import ends with "SQLite error 10: disk I/O error". The later checks of the same test pass: the new table is in the copy and in the keyboard, so the import was saved |
| `testOlderCopyNeverReplacesTheOneOfAnImport` | the imported table is missing in the copy and in the keyboard |
| `testOldDataIsNotPublishedAgainAfterARestore` | the copy and the keyboard have the word from before the restore |
| `testRestoreWaitsForAPublicationThatReadsTheDatabase` | the copy that was running ends with "disk I/O error" |
| `testOlderListOfInputMethodsNeverReplacesTheNewerOne` | the list has the old name |

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. LIME 6.1.38 itself was not run. The code that writes the copy has no lock in 6.1.38 either.

## Root cause

- `publishPendingEditorChanges`, `publishColdSnapshot`, `markTableChangedAndPublish` and the changes of the list in `DBServer` run on several threads, without a common lock.
- `compareEditorTables` opens `cold.limedb` and reads it for a longer time. `ColdPublisher.publish` replaces this file by a rename. iOS then refuses to read the replaced file, and SQLite reports "disk I/O error".
- `ColdPublisher.publish` makes the copy first and puts it in place afterwards. Between these steps, a newer copy can already be there. `publishImJson` has the same order for the list.

## Repair

- One lock for each database (`SharedDatabase.withPublication`). Every writer of the copy and of the list takes it, and also the step of a restore that replaces the database.
- The database is looked up only after the wait, because a restore can replace it in the meantime.
- The stops for the tests (`ColdPublisher.testHook`) exist only in debug builds.

What stays as it was: the format of the copy, and the keyboard, which only reads it.

Cost: a change waits until the copy that is running is ready. The time was not measured.

## Why no regression test found it

- All tests of the copy ran one after the other, for example `ColdPublisherTest.testPublishReplacesExistingSnapshotFile` and `DBServerTest.testPublishPendingEditorChangesPublishesOneSnapshotForSeveralEdits`. No test let a second one start before the first one had ended.
- The fault depends on the time. The keyboard tests met it only by chance, and it looked like a problem of the simulator.
- A copy that failed in the background at the start of LIME gave only a line in the log, and no test looks at it.

## Regression tests

The five tests of the table above. All are in `DataSafetyTest`, and the gate requires the class.

## Results

- All five tests are red on the old code, for the reasons in the table, and green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.

In a first run, the old code had no places for the stops. The five tests then failed only after a timeout. This run proves nothing and does not count here.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [ ] The steps by hand on an iPhone. They depend on the time, so a try without the error proves little.
- [x] Merge.
- [ ] Release.

## Known limits

- The lock works inside the app. The keyboard is another process: it can read the copy at the moment when LIME replaces it. It then tries again later. This was only read in the code.
- If the keyboard already has the old table because of this fault, it takes over the right one when LIME writes the next copy.
