# Issue #357: a text table that is not UTF-8 replaces the good one

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/357
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `5402e5cb`
- Classification: loss of a table, found in our own review
- Affected release: LIME 6.1.38. Earlier versions by reading the code
- Platforms: Android and iOS
- Related: #296 (an import that fails must keep the old table). Rule: `docs/CIN_LIME_SPEC.md` 1.2 and 2.2
- Last reconciled: 2026-12-25

## Problem statement

LIME reads only UTF-8 in `.cin` and `.lime` files. For another encoding, or a single wrong byte, it gave no error. If at least one word was read, the new table replaced the old one, and LIME reported a success. The learned words, which LIME keeps by default, stayed. The rest of the table was gone.

On the iPhone LIME offers no import for an input method that is installed. So there a user first removes it, and then gets an incomplete table without a warning.

## Reproduction and evidence

The tests below, with small files made for them. Each refusal is tested as `.cin` and as `.lime`, with and without the learned words, and compares the table, the learned word, the related words and the message.

The old code here is the code of #349 with only `LimeDB.java` or `LimeDB.swift` from before this repair.

LIME 6.1.38 itself was run on 25 December 2026, and the merged code with the same steps:

| Steps | LIME 6.1.38 | Merged code |
|---|---|---|
| Android (released APK, Android 15 emulator): a Big5 file is opened with LIME over a good table of 自建 | no error; every word is `��` | 檔案不是 UTF-8 編碼（第 1 行）。原有資料沒有變更。 All five words stay |
| iPhone (built from the source of 6.1.38, iOS 18.1 simulator): a file with six words, the fourth is damaged | 文字檔匯入完成，共 3 筆: 自建 is installed with only the first three words | 匯入失敗：檔案不是 UTF-8 編碼（第 6 行）。原有資料沒有變更。 自建 is not installed |

What the old code did in the tests:

| File | iOS | Android |
|---|---|---|
| UTF-8 with one wrong line | only the words before this line are left | the table is replaced, the wrong word is unreadable |
| UTF-8 with a wrong byte in a comment | only the words before the comment are left | the table is replaced |
| Big5, words that are no UTF-8 | refused, the old table stays | the table is replaced, for example `abc` gives `��` |
| Big5, first word is valid UTF-8 by chance | the table is replaced, `abc` gives `ģ` | not reached, see below |
| UTF-16, with and without BOM | refused, the old table stays; the message did not name the encoding | `.lime`: the table is replaced, for example with the row `a b c`, `(g` |
| A NUL in the text | accepted | accepted |

Each Android test stopped at its first file that failed. So Android did not reach a UTF-16 `.cin` or the Big5 file with a valid first word. That 6.1.38 leaves an empty table for a UTF-16 `.cin` is only read in the code.

## Root cause

- iOS: `StreamReader` returns nil for a line that is not UTF-8, and nil also means the end of the file.
- Android: `FileReader` replaces wrong bytes by U+FFFD without an error.
- Both looked only if any word was read, not if the whole file was read.

## Repair

- `LimeDB.importTxtFile` (iOS) and `LimeDB.importTxtTable` (Android) check the whole file before they change anything. A line that is not UTF-8 or has a NUL refuses the file: 檔案不是 UTF-8 編碼（第 N 行）。原有資料沒有變更。
- The check for NUL is needed because the lines of UTF-16 without BOM can be valid UTF-8 by chance.
- Android removes the BOM before it reads the first line. Before, a `.cin` with a BOM lost `%cname` or `%chardef begin` if it was the first line.

All 11 text tables in `Database/` and in the test files pass the new check.

## Why no regression test found it

- `testFault5TextWithoutWordsKeepsTheOldTable` (iOS) and `fault5_importOfTextWithoutWordsKeepsTheOldTable` (Android) use an empty file and a file of zeros. Both have no words, so they were refused before too.
- All other imports of a text in the tests use correct UTF-8.
- No test had a file with some good lines and one wrong line.

## Regression tests

All are in `DataSafetyTest`, and the gate requires the class. "Data" means that the old table was lost or the wrong file was accepted. "Message" means that the old table stayed and only the new message was missing.

| iOS | On the old code | Android | On the old code |
|---|---|---|---|
| `testEncodingUTF16WithBOMKeepsTheOldTable` | red, message | `encoding_utf16WithBomKeepsTheOldTable` | red, data |
| `testEncodingUTF16WithoutBOMKeepsTheOldTable` | red, message | `encoding_utf16WithoutBomKeepsTheOldTable` | red, data |
| `testEncodingBig5KeepsTheOldTable` | red, data | `encoding_big5KeepsTheOldTable` | red, data |
| `testEncodingOneWrongLineKeepsTheOldTable` | red, data | `encoding_oneWrongLineKeepsTheOldTable` | red, data |
| `testEncodingWrongByteInCommentKeepsTheOldTable` | red, data | `encoding_wrongByteInCommentKeepsTheOldTable` | red, data |
| `testEncodingNULKeepsTheOldTable` | red, data | `encoding_nulKeepsTheOldTable` | red, data |
| `testEncodingUTF8WithBOMIsImported` | green, a control | `encoding_utf8WithBomIsImported` | red: the first line is lost, so the table has the name 自建輸入法 |
| `testEncodingExportOfLimeIsImported` | green, a control | `encoding_exportOfLimeIsImported` | green, a control |

## Results

- The tests on the old code, with the results of the table. All 16 are green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] The import of such a file in the app.
- [x] Merge.
- [ ] Release.

## Known limits

- UTF-16 and Big5 are refused, not converted.
- A file with valid UTF-8 but wrong words cannot be recognized, for example Big5 that was already converted with the wrong setting.
- Android imported a file with a single wrong byte before. It refuses it now, and the message names the line.
