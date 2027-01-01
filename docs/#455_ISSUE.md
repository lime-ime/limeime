# Issue 455: removing a table fails with `LimeMacCore.Replacement.Failure` error 0

- Issue: https://github.com/lime-ime/limeime/issues/455
- Branch: `lime7`

## Problem

On LIME 7 macOS, removing an input method table failed with `LimeMacCore.Replacement.Failure` error 0, for every
table, until LIME was restarted. It was first seen after typing with LIME. The failure starts after a file is
imported into 自建.

## Cause

After an import into 自建, the 匯入 page called `DBServer.shared.seedCustomIM()` on the Mac too. `DBServer.shared` is
for the iPad app. In the input method it opened a second connection to the `lime.db` that LIME types from, wrote into
that file, and kept the connection until the process ended.

A change of `lime.db` on the Mac writes a clone and puts it in the place of the file. Before that,
`lime_learning_settle` finishes the old file, which needs it to have no other connection. It answered
`LIME_DATABASE_BUSY` (11). The page showed that as error 0, the number that Swift gives the case `Failure.core`.

Typing is not the trigger: without an import into 自建, no connection stays open after typing with 注音, 行列 or
倉頡, and removal works. With the second connection open, removal also fails without typing.

The same failure came from each change of the file after such an import:

| Action | Before the fix |
|---|---|
| 移除輸入法 | fails |
| 下載 | fails |
| 匯入 | fails |
| 還原資料庫 | fails |
| 還原預設資料庫 | fails |
| 備份資料庫 | works: it copies the file with `VACUUM INTO`, which another connection does not stop |

The first tries right after the import could instead say 資料庫使用中, while the second connection still wrote.

## Fix

The Mac no longer calls `DBServer.shared` after an import into 自建. `MacTables.install` registers 自建 on the clone
that it writes, with the keyboard for the phones that the call gave it. The iPad does what it did before.

No feature is off or limited.

## Why no test found it

The removal tests called `changeDatabase` without the step that the page runs after an import into 自建, and did not
type with an imported table first. That step was inside a private method of the view, out of reach of a test. A test
process also gives `DBServer.shared` a folder of its own, while the tests of the input method load `lime.db` from
another one, so a second connection to the same file could not happen there.

## Test

`DatabasePageTests.testLIMEDatabaseIsChangedAfterTypingAndAnImportIntoTheOwnTable`: LIME loads `lime.db` from the
folder that `DBServer.shared` uses, as in the app. It imports a `.lime` file into 自建 as the page does, types two
words with it, and then removes two tables, downloads, imports, backs up, restores and restores the default, typing
before each one. It needs a `LIME_DATABASE` with the 注音, 行列 and 倉頡 tables.
