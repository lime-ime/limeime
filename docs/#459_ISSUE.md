# Issue #459: A word picked while the keyboard database is replaced is not saved

Issue: https://github.com/lime-ime/limeime/issues/459

## Current status

The repair is in `master`. It is not in a release yet.

## Problem statement

The keyboard can replace its database file after a restore or when it rebuilds a damaged database. A word, phrase or related pair learned around that moment can go to the old file or to a closed database and be missing afterwards. A reopened database also lost the current table and settings.

## Reproduction and evidence

Seven tests with synthetic data, on an iOS 18.1 Simulator. A second database server with its own connection stands for another keyboard process. Without the repair all seven failed; with it all seven passed. Without the repair the Simulator refused some of the old writes with `disk I/O error` or `out of memory`, which the keyboard logged. What a real iPhone does with such a write is not established.

## Affected platforms

iOS. 6.1.38 and 6.1.39 by reading the source of their tags; neither release was run. Android was not examined.

## Root cause

Learning writes on a background queue through the database object that is open. A replacement puts a different file under the same path. The protection around a replacement works inside one process only, and learning did not check whether the file had been replaced or the database closed.

## Fix

- A database object remembers the number of the file it opened and can tell whether another file has taken its place.
- Before writing a learned word, pair or phrase, the learning queue waits for a replacement in this process and reopens a replaced file.
- After the write it checks again, and writes again if the file was replaced, or if the write failed while the database was changed.
- A reopened database keeps the table and settings of the one before.
- A debug build has two test hooks; a release build does not.
- The database format and `lime.db` are unchanged.

A write is tried at most three times. If the database is replaced during all three, the word is not saved and a line is logged.

## What stays the same

- What is learned, and when, is unchanged. Password fields are still not learned from.
- Waiting happens on the learning queue. A search that arrives while the database is being reopened waits for the new one.
- No new database, table or lock between processes.
- No feature is switched off, hidden or limited.

## Why no regression test found it

The existing tests replaced the database, or changed rows while a pick waited, inside one process. None picked a word while a replacement was running, or through a second database object that still had the old file open.

## Regression tests now

All in `LimeTests/DataSafetyTest`:

- `testAWordPickedInAnotherKeyboardProcessAfterATakeoverIsSaved`
- `testADatabaseThatIsOpenedAgainKeepsItsSettings`
- `testWordsPickedWhileTheDatabaseIsReplacedAreSaved`
- `testAWordPickedWhileAReplacementFailsIsSavedOnce`
- `testAnotherKeyboardProcessSearchesItsOwnTableAfterATakeover`
- `testAPhraseTypedInAnotherKeyboardProcessAfterATakeoverIsSaved`
- `testAWordPickedInAnotherKeyboardProcessAfterARebuildIsSaved`

## Verification done and still open

Confirmed, on an iOS 18.1 Simulator with Xcode 27.3, on the tree with this repair and the repair for restored scores lost at removal:

- The seven tests fail without this repair and pass with it.
- 16 focused tests (seven for this repair): 16 passed.
- Seven test suites: 717 tests, 712 passed, 0 failed, 5 skipped.

Still needs a test:

- A real iPhone, with two keyboard processes alive at the same time.
- A signed build.
- Upgrade from 6.1.39, including an old keyboard process that stays alive through the upgrade.
- This repair alone, without the other one.
- iOS 26 and 27.

## Known limits

- A word can count once too many. The new file can already hold the write before it is tried again, in two rare orders: the word reached the app and the keyboard database was then rebuilt from the app's; or a backup made just after the write was restored and taken over. In both, this must happen between the write and the check after it. This is accepted. It was found by reading the source and has not been run.
- Two keyboard processes: a write made after the other process has finished with the old file and before it has put the new one in place is still lost.
- A related word pair can still be dropped if its write meets a replacement that then fails, or a replacement that begins just after the check.
- A phrase can still be dropped if a replacement starts while its codes are being read.
- The recently used emoji list has the same kind of write and is not changed.
- A word that is already lost is not restored.
- Tests log SQLite's "vnode unlinked while in use", with and without the repair. That no connection ever touches a removed file is not shown.
