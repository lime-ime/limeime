# Issue #296: Android: an import of a wrong file empties the table or deletes the whole database, and shows a success

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/296
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the import has had this order since 6.0.0 at the latest
- Platforms: Android
- Last reconciled: 2026-12-24

## Problem statement

An import clears the table first and reads the file afterwards. A file without the table, an empty table, a wrong checksum, a text without words or a missing file leaves an empty table. A file that is no database or is cut off makes Android delete the complete `lime.db`. In all cases the user reads "資料庫匯入完成".

## Reproduction and evidence

- Real 6.1.38 app: after the import of a damaged table for 注音 the app showed "資料庫匯入完成", and after the next start all other tables were gone.
- Automatic tests on the code before the repair: table empty after six kinds of wrong files; the file `lime.db` gone after three kinds.

## Affected platforms

- Android: yes.
- iOS: such files are refused before the table is cleared. It has a smaller fault of its own (see [#308](./%23308_ISSUE.md), a damaged table that still has words).

## Root cause

- `LimeDB.importDb` deletes the rows of the table and of `im`, attaches the file and catches every exception with only a log line.
- `DBServer.importZippedDb` simply returns if the ZIP cannot be unpacked, and `SetupImController.importZippedDb` shows `setup_im_import_complete` in every case.
- The default error handler of Android's SQLite deletes the main database if an attached file is no database or is damaged.
- Learned words were saved before the import and put back after it in separate steps. If the last step failed, the words were missing and the user still saw a success.

## Fix

- The file is unpacked and checked alone, before it is attached.
- Old rows, new rows and learned words change in one transaction, for `.limedb` and for text files.
- LIME uses its own error handler, which never deletes a database.
- A failed import shows an error and leaves everything as it was.

What stays as it was: the accepted file formats, and the choice to keep the learned words.

Commits: `dc7c5025`, `e40c8a1e`.

## Why no regression test found it

- `DBServerTest.testDBServerImportBackupDb` imported an empty file, accepted an exception and ended with an assertion that is always true. It even emptied the table without noticing.
- `testDBServerImportTxtTableWithEmptyFile` and `...WithNonExistentFile` checked nothing afterwards.
- `LimeDBTest.testLimeDBImportBackupWithInvalidFile` used only a file that does not exist.
- `SetupImControllerFlowsTest` looked only if the methods exist, so nobody checked the success message.
- The good round trips cleared the table themselves before the import.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `fault5_importWithoutTheTableKeepsTheOldTable` | Android | yes, in a run on the code before the repair |
| `fault5_importOfEmptyTableKeepsTheOldTable` | Android | yes, in a run on the code before the repair |
| `fault5_importOfZipWithWrongChecksumKeepsTheOldTable` | Android | yes, in a run on the code before the repair |
| `fault5_importOfRelatedWithoutTheTableKeepsTheOldPairs` | Android | yes, in a run on the code before the repair |
| `fault5_importOfTextWithoutWordsKeepsTheOldTable` | Android | yes, in a run on the code before the repair |
| `fault5_importOfMissingTextKeepsTheOldTable` | Android | yes, in a run on the code before the repair |
| `fault5b_importOfFileThatIsNoDatabaseKeepsAllOfTheOldData` | Android | yes, in a run on the code before the repair |
| `fault5b_importOfRelatedThatIsNoDatabaseKeepsAllOfTheOldData` | Android | yes, in a run on the code before the repair |
| `fault5b_importOfCutOffDatabaseKeepsAllOfTheOldData` | Android | yes, in a run on the code before the repair |
| `fault5_importOfDamagedTableThatStillHasWordsKeepsTheOldTable` | Android | not run there; only concluded from reading the old code |
| `learned_importThatCannotPutThemBackIsRefused` | Android | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The real app after the repair refuses a file that is no database and shows the reason.
- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.

## Known limits

- A cut-off `.cin` file without the line `%chardef end` cannot be recognized as incomplete, because this line is optional.
