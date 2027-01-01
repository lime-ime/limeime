# Issue #416: macOS first keys are typed as plain text while 大易 is added to an existing database

## Status

- GitHub issue: https://github.com/lime-ime/limeime/issues/416
- Classification: `bug`, macOS
- State: open; repaired on branch `jrywu/lime7-macos`, passes the automated tests on arm64 and x86_64, **not yet typed live**
- Source: live typing test of the macOS build of `02bbb662`
- Confirmed environment: LIME 7 for macOS, commit `02bbb662`

## Problem statement

When an existing `lime.db` has no 大易 table, LIME adds it at startup. Keys typed during that time reach the application as plain text.

## Source evidence inspected

- `LimeIME-macOS/Sources/LIME/main.swift`: `Database.prepare` ran on the main thread after the `IMKServer` was up.
- `LimeIME-macOS/Sources/LimeMacCore/Database.swift`: `prepare` added 大易 by merging a package into a snapshot of `lime.db` and renaming the snapshot over the file.

## Cause

The copy blocked the main thread, which also handles keys. The client waited, gave up, and passed the keys through. A snapshot that replaces the file would also lose learning written during the copy, once typing goes on meanwhile.

## Fix

- `LimeInputController.load` prepares the database on a background queue.
- `Database.addDayi` copies the table and its `im` rows from the seed into the live `lime.db` in one transaction. There is still one `lime.db`.
- While 大易 is chosen and its table is not ready, LIME holds the typed keys, shows 詞庫準備中…, and composes them when the table is ready. 大易 stays chosen and available.
- The other input methods type and learn during the copy. A lookup that meets the commit lock is tried again.
- Command, Control and Option keys, and a first key that types no character, stay with the application. If the user changes the input method or turns on 英數 mode meanwhile, held keys go to the application as typed. Cursor keys pressed after held text are dropped.

## Why no test found it, and which test finds it now

The tests called `Database.prepare` and waited for it, so none typed during the preparation. `PreparationTests` now holds the table copy closed and types meanwhile:

- `testDayiKeysWaitForASlowTableCopyAndAreComposed`: nothing reaches the application until the table is ready, then 天 is composed.
- `testOtherMethodsTypeAndLearnWhileDayiIsAdded`: 注音 types and learning is written during the copy, and it stays.
- `testSwitchingMethodGivesHeldKeysBack`: held keys are not lost.
- `testALookupOutlastsACommitLock`: a lookup waits out the commit.

## Remaining verification

Start LIME live with a database that lacks 大易 and type at once, in 大易 and in 注音.
