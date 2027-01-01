# Issue #423: iOS text reimport drops the U+3000 倉頡 mapping

Issue: https://github.com/lime-ime/limeime/issues/423

## Status

The repair is in `master` and not in a release yet. Test results are from an emulator and a Simulator.

## Problem statement

The 倉頡 mapping `zxaa` → U+3000 (IDEOGRAPHIC SPACE) is exported as `zxaa|　|14|15`. The iOS importer trims the word with the Unicode whitespace set, finds it empty and drops the row.

## Affected versions

iOS LIME 6.1.38 and 6.1.39 (`f0fa327339e420253e1efc856b3d4e3ea6c6ed6d`). Android keeps U+3000 in a normal table, because Java `trim` does not remove it.

## Reproduction

In the custom table, add `zxaa` → U+3000 between ordinary mappings, export the table to `.lime`, and import that file again. The neighbouring rows return; the `zxaa` row does not.

The record editor on iOS also refused to save such a row, for example after a change of its score.

## Cause and repair

The importer removed all Unicode whitespace from the line and then from the word. For pipe-delimited `.lime` rows it now keeps trailing text of the line, and keeps a word that consists only of U+3000. Empty words and words made only of ASCII spaces are still rejected. Other words, `.cin` files and other delimiters are trimmed as before.

The record editor trimmed the word the same way before it checked it for emptiness. It now judges the word as the importer does: U+3000 alone is accepted; an empty word, or one made only of other white space, is still refused. The Android editor already keeps such a word, because Java `trim` does not remove U+3000.

On Android, an exported table whose only row is `zxaa|　|14|15` and that has no header lines was read as space-delimited and lost. The Android repair of the literal `#` mapping covers this case as well.

## Behavior changes

- On iOS, in a `.lime` file delimited by `|`, a word made only of U+3000 is now kept. A row without a base score gets the filled score that other words get: at least 2 for the first row of a code.
- In the same files, a line such as `#|text` is now read as a mapping for the code `#`, no longer as a comment (see issue #422).
- On iOS, the record editor now adds and saves a word made only of U+3000. The code field and the related word table are judged as before.
- `.cin` files and tab, comma or space delimited files are unchanged, also small ones: they still trim U+3000.

## Why no regression test found the fault

The export and import tests use visible characters as words. None used a word made only of a Unicode space, so Unicode trimming could not be seen. The row order test also uses ordinary words.

## Regression tests that find it now

- iOS `LimeDBTest`: `testTextExportAndImportPreservesIdeographicSpaceWord`, `testTextImportPreservesTerminalIdeographicSpaceWithBOMAndCRLF`, `testTextExportAndImportKeepsLiteralHashAndIdeographicSpaceScorePairs`.
- iOS record editor: `testRecordEditorSavesIdeographicSpaceWordAndRefusesEmptyWords`.
- Android `LimeDBTest` (single row and very small table): `textImportKeepsSoleUnescapedIdeographicSpaceRowOnLfAndCrlf`, `textImportKeepsSoleFourFieldIdeographicSpaceRowOnLfAndCrlf`, `textExportAndImportKeepsLiteralHashAndDocumentedShortRows`.

## Verification

Tested tree: identifier `7e965b0d6bf7f3c8317d9e8a25ff1f8958a1a83469f833f13334431d6e03b7a6` (SHA-256 of its file list), based on `6168ce13ff367bcd201ff4f91f40ead04230928a`. The files of LimeStudio, LimeIME-iOS, Database and scripts in `master` after this repair are identical to it.

- iOS, the first 6 new import tests: without the repair 5 failed and 1 control passed; with the repair 6 of 6 passed. One expectation was corrected after its first run: a filled base score is at least 2 for the first row of a code.
- Android, the first 8 new tests: without the repair 5 failed and 3 controls passed; with the repair 8 of 8 passed.
- Run of 2026-12-31, record editor test: passed. It was not run without the repair.
- Run of 2026-12-31, iOS complete `LimeTests`: 1485 tests, 1480 passed, 0 failed, 5 known skips. It includes the import and export test classes.
- Run of 2026-12-31, Android: unit tests 70 of 70 passed; device tests 1485, 1477 passed, 0 failed, 8 known skips.
- Devices and tool versions: Android emulator API 35 arm64; Xcode 27.3 (27C47), iPhone 16 Pro Max Simulator, iOS 18.1. The first results above are of 2026-12-30.

## Uncovered

No physical device, no manual import through the app's file picker, and no use of the record editor by hand. On iOS, U+3000 at the start or end of a longer word is still trimmed, and U+3000 in the related word table is not preserved.
