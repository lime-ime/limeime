# Issue #352: Android: a word shared from another app cannot be added

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/352
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `2040cce1`
- Classification: a function that did not work since 6.0.0; possible loss of a table in 6.1.38
- Affected release: LIME 6.1.38; the same code since 6.0.0, and 5.0.x could add the word (read)
- Platforms: Android. The iPhone has no such function
- Related: #296 (the import empties the table before it reads the file), #312 (the dialog said that a word was saved when it was not)
- Last reconciled: 2026-12-25

## Problem statement

A word that is shared to LIME should be added to a table or to the related words. Instead, LIME opened the dialog for the import of a file, and every choice ended in an error.

In 6.1.38 the import empties the chosen table before it opens the file (#296). So there, sharing a word and choosing an input method also empties its table. **This is confirmed in LIME 6.1.38:** the table of 注音 had 34,833 rows before and none after. The related words stayed. The code before this repair already had the repair of #296, so its tables stayed.

## Reproduction and evidence

Seen in the app with the old code on the Android 15 emulator:

1. Share a word to 萊姆. The dialog of the file import opens, with the list of the input methods and 還原輸入法選字喜好. There is no field for the code.
2. Choose an input method. LIME says 匯入失敗，可能是檔案毀損或格式錯誤，請再試一次. The word is not added.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. A few entry points that the tests need were added to it with the old behaviour, so that the tests compile.

LIME 6.1.38 itself was run on 25 December 2026: the released APK on an Android 15 emulator, by a script that taps the screen like a user, and the same steps with the merged code.

| | LIME 6.1.38 | Merged code |
|---|---|---|
| After the word is shared | the dialog of the file import | the dialog that asks for the table and the code |
| After 注音 is chosen | the message `Source file reading error.` | the word is saved |
| Rows of 注音, before and after | 34,833 and 0 | 97,925 and 97,926 |

The tables have a different size because the next version brings a new table of 注音. In 6.1.38 the loss was seen in three runs.

## Root cause

`IntentHandler.handleSendText` gave the shared text to the import of files, which used it as a path. The dialog for a shared word, `ImportDialog.newInstance`, was still there, but nothing called it.

Because this dialog did not open, nobody could see its other faults:

- The button for the related words was always off, because the related words are not in the list of the input methods.
- A word that was in the table already got the score 1 and lost what LIME had learned.
- The question if the word is saved was built as SQL text, so an apostrophe in the word broke it.
- LIME also said that the word was added if only another code had it.

## Repair

- A shared text opens the dialog that asks for the table and the code.
- The button for the related words works for two or more characters. One emoji or one rare character counts as one.
- A word that is there already keeps its score and counts one more use.
- `hasRecord` looks for the code and the word with bound values.
- A shared file is refused with a message. It must be opened with LIME, not shared.

## Why no regression test found it

- `processTextPlainCinIntent_doesNotCrash` in `IntentHandlerTest` shares a text, but the text is the path of a file, so it tested the wrong behaviour. It ends with `assertTrue(..., true)` and looks at no dialog and no table.
- `ImportDialogTest` checks only that the class and its methods exist.

## Regression tests

All are required by the gate. The first four and the sixth are in `DataSafetyTest`, the fifth is in `IntentHandlerTest`.

"Second run" means the old code with only the opening of the dialog repaired. It shows the faults behind the first one.

| Test | On the old code | Second run |
|---|---|---|
| `sharedText_isAddedToTheTable` | red: the import dialog opens | red: the dialog does not close, because the word was not saved |
| `sharedText_isNeverReadAsSql` | red: the same | red: the same |
| `sharedText_neverLowersALearnedScore` | red: the same | red: the score is 1 instead of 8 |
| `sharedText_isAddedToTheRelatedWords` | red: the same | red: a check fails without a text; by the code it is the button that is off |
| `sharedFile_isNotOfferedAsAWord` | red: a dialog opens for a shared file | not run |
| `add_saysIfOnlyAnotherCodeHasTheWord` | red: LIME says that the word was added | not run |

## Results

- LIME 6.1.38 and the old code in the app: the wrong dialog and the error. The merged code: the word is saved and can be typed (pictures).
- All six tests are red on the old code and green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] The loss of a table in 6.1.38.
- [x] The same steps in the app with the repair.
- [x] Merge.
- [ ] Release.

## Known limits

- A shared text with several lines is offered as one word.
- A table that 6.1.38 has emptied does not come back by the update. It needs a backup or a new installation of the input method.
