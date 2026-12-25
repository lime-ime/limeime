# Issue #356: a learned score can go to another word if the table is replaced

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/356
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `f786fff6`
- Classification: wrong order of the candidates; no word and no code is lost by this fault
- Affected release: LIME 6.1.38, by reading its code
- Platforms: iOS: words of a table and related words. Android: only related words, because a word of a table is found by its text
- Related: #337 is another fault of the synchronization between the app and the keyboard
- Last reconciled: 2026-12-25

## Problem statement

LIME noted a picked word by its row number. If an import or, on iOS, the synchronization replaced the table before the score was saved, the number belonged to another word. That word got the score, and the picked one did not.

## Reproduction and evidence

The fault depends on the time, so it is shown by tests that stop LIME at the right moment. It was not seen by hand.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. A few entry points that the tests need were added to it with the old behaviour, so that the tests compile. LIME 6.1.38 itself was not run.

What the tests saw on the old code:

| Case | Expected | Old code |
|---|---|---|
| iOS, 測試 (`zzq`) is picked while a synchronization replaces the table | 測試 goes from 5 to 6 | 別 (`other`), a word that nobody picked, goes from 3 to 8, and the keyboard also tells the app that 別 was learned |
| iOS, a pair of related words after the table was replaced | 萊加 has 1 | 萊加 has 11, because the keyboard still had the score of 萊姆 in its memory |
| Android, 萊姆 is picked during an import of the related words | 萊姆 has 6 and 萊茵 has 3 | 萊姆 has 5 and 萊茵 has 10 |
| Android, the picked pair is not in the new table | 萊茵 keeps 3 | 萊茵 has 10 |

## Root cause

- iOS: `updateScore(id:score:tableName:)` wrote the score to a row number, and took the code and the word for the list of learned words from that row.
- Android: `addScore` updated a related pair with `_id = …`.
- Both kept the scores of the related pairs in memory by row number (`relatedScore`). Nothing cleared it on iOS when a synchronization replaced the table.

## Repair

- iOS finds the word by its code and its text, in the same transaction as the write. The score counts up from the row that is there now. The row number decides only between equal rows.
- Both find a related pair by its two words, also together with the write.
- The scores in memory are gone. The table has the same numbers.
- If the new table does not have the word, no score is written.

## Why no regression test found it

The tests of the scores pick a word and save its score in the same table. No test replaced the table between the two steps, and no test used a row number that belonged to another word afterwards.

## Regression tests

All are in `DataSafetyTest`, and the gate requires the class.

| Test | Platform | On the old code |
|---|---|---|
| `testPickRaisesItsOwnWordAfterASyncReplacedTheTable` | iOS | red, see above |
| `testPairKeepsItsOwnScoreAfterASyncReplacedTheTable` | iOS | red, see above |
| `testPickedRelatedWordRaisesNoWordOfTheInputMethod` | iOS | green, a control: a picked related word never raised a word of a table |
| `pickedRelatedPair_keepsItsScoreIfAnImportReplacesTheTable` | Android | red, see above |
| `learnedRelatedPair_keepsItsScoreIfAnImportReplacesTheTable` | Android | red: 萊茵 has 11 instead of 4 |
| `pickedRelatedPair_thatTheImportRemovedRaisesNoOther` | Android | red, see above |

In its first run, the control was red only because the test expected a list that LIME makes at the first learned word. The test was corrected and passes on the old code.

## Results

- The five other tests are red on the old code, and all six are green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] Merge.
- [ ] Release.

## Known limits

- A score that went to the wrong word before the update cannot be recognized. Picking the right word a few times brings it to the front again.
