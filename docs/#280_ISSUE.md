# Issue #280: An edited or imported 注音 word is found under its old keys without tones

Issue: https://github.com/lime-ime/limeime/issues/280

## Current status

The repair comes in the same pull request as this report. It is not in a release yet.

## Problem statement

注音 rows have two codes: one with tones and one without. An edit changed only the first one. The word is then found with tones under the new keys, but without tones only under the old ones.

## Reproduction and evidence

| Typed after the edit of 你 from `su3` to `ru3` | 6.1.38 | Repaired |
|---|---|---|
| `ru3` | 你 | 你 |
| `ru` | no 你 | 你 |
| `su` | 你 is still there | no 你 |

- A `.limedb` file with an old or empty value keeps it at the import on both platforms. Text files (.cin, .lime) are right, and so are the 注音 tables that LIME offers for download.
- iOS only: after 注音 is removed and installed again with the learned words, a learned word that is not in the new table has no code without tones. It is missing for input without tones.
- Pictures from both platforms exist.

## Affected platforms

Android and iOS, LIME 6.1.38, only the 注音 tables. The learned words that come back without the value are iOS only.

## Root cause

- The update in `LimeDB` wrote `code` and not `code3r`.
- The import of a `.limedb` copied `code3r` from the file.
- `TableSyncEngine.swift` (iOS) put learned words back without `code3r`.

## Fix

The value is always calculated from the code with tones: at an edit, at an import of a `.limedb`, for learned words that come back, and when the iOS keyboard gives a learned word to the app (08316dcb, 3f44189c). Scores and the order are unchanged. Other tables are unchanged.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **Tests of the edit existed, but they tested only a part.** `testLimeDBUpdateRecordWithValidData` (both platforms) changes the score of a related word, not the code of a 注音 word.
- **That test cannot fail.** On Android it ends with `result >= 0`, on iOS with `XCTAssertGreaterThanOrEqual(result, -1)`. An update that changes nothing passes too.
- **No test read the value.** `code3r` appears in the tests of 6.1.38 only where a table or a row is created, not where a result is checked after an edit. One iOS test of the import compares it for the table 自建, which does not use it for the search.
- No test edited a word in the app and then typed it on the keyboard.

## Regression tests now

- Android: `LimeDBTest/editOfCodeWritesTonelessCode`, `LimeDBTest/importWritesTonelessCode`.
- iOS: `LimeDBTest/testEditOfCodeWritesTonelessCode`, `LimeDBTest/testImportWritesTonelessCode`, `TableSyncEngineTest/testLearnedPhoneticRowsComeBackWithTonelessCode`.

All five failed on the old code in runs and pass on the new. They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- The fault after an edit, after an import and for learned words: five tests fail on the old code.
- The repair: they pass on an Android emulator and an iOS 18.1 simulator, with pictures.

Still needs a test:

- iOS 26 and 27.
- A real phone.

## Known limits

- Wrong values that are already saved stay. After the update, save the word again, or export 注音 as `.limedb` and import it again. Scores are kept.
- A restored backup brings its old values back.
