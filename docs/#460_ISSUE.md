# Issue #460: Android loses learned words while the database is held for more than 5 seconds

Issue: https://github.com/lime-ime/limeime/issues/460

## Current status

The repair is in `master`. It is not in a release yet.

## Problem statement

While LIME imports a table, exports one, or backs up or restores the database, it holds the database. A learning write that meets the hold waits 5 seconds and then gives up. If the operation takes longer, the picked word's score, a new word, a related word pair or a learned phrase is missing afterwards. A warning is logged for most of these writes; a phrase whose codes cannot be read is dropped without it. Nothing is shown to the user.

## Reproduction and evidence

Six tests with synthetic data. Five keep a hold longer than 5 seconds, one of them with a real text import of generated rows; the sixth is a control with a short hold. On an Android emulator (API 35, arm64):

- Without the repair, the five long hold tests failed with the predicted messages and the control passed.
- With the repair, all six passed and no "a word or score was not saved" warning was logged.

## Affected platforms

Android. 6.1.38 and 6.1.39 by reading the source of their tags; neither release was run.

## Root cause

A background thread waits at most 5 seconds for a held database. The learning writes then return without writing, and nothing tries them again.

In the backup, the hold was also released before the database was opened again with a forced close, so a waiting write could meet the closing database.

## Fix

- Before each learning write, and before the code lookup of phrase learning, the learning thread waits until the database is no longer held, however long that takes. It holds no lock while it waits. The main thread never waits.
- The hold flag is `volatile`, because these threads read it.
- A backup now opens the database again first and releases the hold after that. No test covers this order.

No write is repeated, so this adds no way to count a pick twice. The database format and `lime.db` are unchanged. No feature is switched off, hidden or limited.

## A behavior change to know

A pick made before or during a long import is written into the new table, **also with 「還原已學習記錄」 (or 「還原輸入法選字喜好」 in the import dialog) off**:

- The score of the picked word becomes the higher of its score in the new table and its score at the time of the pick, plus 1. So a score from before the import can come back for that word.
- A learned word, phrase or related pair can be added to the freshly imported content.

The same applies to a restore of a backup and to 「還原預設資料庫」. Before the repair this happened only if the hold ended within 5 seconds.

## Why no regression test found it

No earlier test had a learning write meet a hold longer than 5 seconds and then expected the write.

- `pickedRelatedPair_keepsItsScoreIfAnImportReplacesTheTable` and `learnedRelatedPair_keepsItsScoreIfAnImportReplacesTheTable` release the hold as soon as the learning thread waits.
- `add_saysIfNothingWasSaved` holds the database to check the word editor's message. It is not a learning path.
- `testLimeDBDatabaseHold` checks the hold flag and writes nothing during it.

## Regression tests now

All in `DataSafetyTest`:

- `word_learnedDuringALongHold_isSaved`
- `score_learnedDuringALongHold_isSaved`
- `pairAtTheEndOfAnInput_duringALongHold_isSaved`
- `phrase_learnedDuringALongHold_isSaved`
- `learning_duringAShortHold_isSaved`
- `pickDuringALongTextImport_isSaved`

The last test is skipped on a device that imports too fast to hold the database for 5.5 seconds. A skip proves nothing.

## Verification done and still open

Confirmed on an Android emulator (API 35, arm64), with a tree that differs from this change only in two test comments:

- The six tests, without and with the repair, as above.
- Seven test classes with the repair: 759 tests, 0 failed, 0 skipped. They were not run without it.

The results of the complete run on the tree to be merged are in the pull request.

Still needs a test:

- A physical phone, above all a slow one: how long the largest download, import, export, restore and backup hold the database.
- Typing in another app by hand during a large import.
- Memory and thread count during a long hold.
- A signed build and an upgrade from 6.1.39.

## Known limits

- If Android ends the process while learning waits, what was waiting is lost.
- The wait has no time limit. Each pick and each ended input keeps its thread until the hold ends. The number and memory of these threads were not measured.
- English word and emoji usage counts are written on the main thread at the pick and still fail during any hold.
- If a new hold begins between the end of the wait and the write, the old 5 second limit applies.
- A write already under way when a backup or restore closes the database can still fail.
- A word that is already lost is not restored.
