# Issue #422: Text reimport drops a literal `#` mapping

Issue: https://github.com/lime-ime/limeime/issues/422

## Status

The repair is in `master` and not in a release yet. Test results are from an emulator and a Simulator.

## Problem statement

A mapping whose code is the ASCII `#` and whose word is `＃` (U+FF03) is exported as a normal row, `#|＃|12|13`. The Android and iOS text importers read every line that starts with `#` as a comment, so the row is lost on reimport.

## Affected versions

LIME 6.1.38 and 6.1.39 (`f0fa327339e420253e1efc856b3d4e3ea6c6ed6d`), Android and iOS.

## Reproduction

In the custom table, add ordinary mappings before and after `#` → `＃`, export the table to `.lime`, and import that file again. The neighbouring rows return; the `#` row does not.

A very small exported table without header lines is hit harder on Android. The space in `%chardef begin` and `%chardef end` then decides the delimiter: the mappings are lost and the two `%chardef` lines are stored as mappings. A table with a single row is lost the same way, whatever its code is.

## Cause and repair

Both importers tested only the first character of a line. In a pipe-delimited table, a line that starts with `#|` is now a mapping when it has two to four fields, the first field is exactly `#`, the word is not empty and the score fields are integers. Every other `#` line stays a comment, also `# | text` with a space after `#`, on both platforms. Delimiter detection uses the same rule, and Android recognises a single unescaped pipe row between the `%chardef` lines.

## Behavior changes

- **In a file delimited by `|`, a line such as `#|text` is now read as a mapping for the code `#`, no longer as a comment.** This applies to two to four fields with a non-empty word and integer scores, also in the related word table. A banner such as `#|----` in such a file becomes a mapping too. Other `#` lines, for example `# text`, stay comments.
- A line such as `# | text` stays a comment: only a line that starts with `#|` can be a mapping.
- `.cin` files are unchanged.
- Tab, comma and space delimited files keep every `#` line as a comment, including `#|` lines, and such lines at the top do not change the delimiter.
- On Android, an exported table whose only row is delimited by `|`, between `%chardef begin` and `%chardef end`, is now read correctly.

Small tables that stay unchanged (from reading the code, not from a run): on Android, a table between `%chardef` lines with a single tab or comma delimited row and no header is still read as space delimited, so the row is lost and the `%chardef` lines can be stored as mappings. So is a single `|` row whose word holds an ASCII space, a comma or a tab, or whose line holds a backslash, without a `lime-text-v2` header. iOS takes the delimiter from the first mapping row and does not have this effect.

## Why no regression test found the fault

The round trip tests export and import ordinary codes and words. The row order test checks ordinary codes only. No test put a literal `#` code into a table, so none compared a data line starting with `#` with a real comment.

## Regression tests that find it now

- Android `LimeDBTest`: `textExportAndImportKeepsLiteralHashAndDocumentedShortRows`, `textImportKeepsSoleUnescapedLiteralHashFourFieldOnLfAndCrlf`, `textImportKeepsSoleUnescapedLiteralHashShortRowOnLfAndCrlf`.
- iOS `LimeDBTest`: `testTextExportAndImportKeepsLiteralHashCodeAndComments`, `testTextImportAcceptsSupportedLiteralHashFieldCountsAndRejectsMalformedScores`, `testTextExportAndImportKeepsLiteralHashAndIdeographicSpaceScorePairs`.
- `# |` comment lines in a pipe delimited file: `testTextImportIgnoresSpacedHashPipeCommentsInPipeDelimitedFile` (iOS), and the control `textImportIgnoresSpacedHashPipeCommentsInPipeDelimitedFile` (Android).
- Controls, passing before and after: `textImportIgnoresHashPipeCommentsInTabDelimitedFile` and `textImportKeepsTabDelimitedEscapedFile` (Android), `testTextImportIgnoresHashPipeCommentsInTabDelimitedFile` (iOS).

## Verification

Tested tree: identifier `7e965b0d6bf7f3c8317d9e8a25ff1f8958a1a83469f833f13334431d6e03b7a6` (SHA-256 of its file list), based on `6168ce13ff367bcd201ff4f91f40ead04230928a`. The files of LimeStudio, LimeIME-iOS, Database and scripts in `master` after this repair are identical to it.

- Android, the first 8 new tests: without the repair 5 failed as predicted and 3 controls passed; with the repair 8 of 8 passed.
- iOS, the first 6 new tests: without the repair 5 failed and 1 control passed; with the repair 6 of 6 passed.
- Run of 2026-12-31, `# |` comment test (iOS) and its Android control: both passed. The iOS test was not run without the repair.
- Run of 2026-12-31, iOS complete `LimeTests`: 1485 tests, 1480 passed, 0 failed, 5 known skips. It includes the import and export test classes.
- Run of 2026-12-31, Android: unit tests 70 of 70 passed; device tests 1485, 1477 passed, 0 failed, 8 known skips.
- Devices and tool versions: Android emulator API 35 arm64; Xcode 27.3 (27C47), iPhone 16 Pro Max Simulator, iOS 18.1. The first results above are of 2026-12-30.

## Uncovered

No physical device and no manual import through the app's file picker. A code that begins with `#` and is longer than `#` is still read as a comment.
