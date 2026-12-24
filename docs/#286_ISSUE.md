# Issue #286: The order of equal candidates changes after a text export and import

Issue: https://github.com/lime-ime/limeime/issues/286

## Current status

The repair comes in the same pull request as this report. It is not in a release yet.

## Problem statement

A text export writes the rows sorted by the word. Candidates with equal scores have no other order than the one of the table. So after an export and an import, many candidates change places. No row is lost.

## Reproduction and evidence

- Import three rows for one code with equal scores: 中, 一, 大. Export the table as .lime and import it again. Before: 中一大. After: 一中大.
- Pictures from both platforms show the list before and after.
- A table with scores is affected only where two scores are equal.

## Affected platforms

Android and iOS, LIME 6.1.38. On iOS since the first version of the export (6bb678b8, April 2026). On Android longer than the present project history shows directly (before 6494cd03).

## Root cause

`exportTxtTable` used the function that fills the list of the table editor (`getRecordList` and its Android counterpart). That function sorts by the word.

## Fix

The export reads the rows in the order of the table (45e4af91). The list in the table editor is still sorted by the word. The format of the file is unchanged. A file that was exported earlier keeps its wrong order; the original order cannot be calculated from it.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **Tests existed, but they tested only a part.** `testDBServerExportTxtTableAndImportTxtTablePair` and `testLimeDBExportTxtTableAndImportTxtTableWithDataConsistency` (both platforms) export a table and import it again. They check that the words are there again, not their order.
- **The order was tested only for the import.** `testCinImportPreservesDuplicateCodeOrderWhenSelectionSortDisabled` (iOS) and `cinImportPreservesDuplicateCodeOrderWhenSelectionSortDisabled` (Android) check it for a .cin file, without an export before.

## Regression tests now

Android `LimeDBTest/textExportAndImportKeepTheRowOrder` and iOS `LimeDBTest/testTextExportAndImportKeepTheRowOrder`, with sorting on and off. Both passed with the repair. They did not run on the old code; that they fail there is read, and the pictures show the fault.

They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- The changed order: pictures from an Android emulator and an iOS simulator.
- The repair: the tests pass on both platforms.

Still needs a test:

- The new tests on the old code.
- A real phone.

## Known limits

A text file does not save the original row numbers, only the order.
