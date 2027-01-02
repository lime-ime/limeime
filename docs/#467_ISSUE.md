# Issue #467: A learned phrase is counted twice per use once its pair score is above 20

Issue: https://github.com/lime-ime/limeime/issues/467

## Current status

The repair is on `lime7`, for iOS and Android, for both ways in which one use counted twice. It is not in a release yet.

## Problem statement

One use of a phrase raises its count in `ngram` by 2 instead of 1. Such phrases rank higher than they should. No learned word is lost. It happens in two cases:

- A learned word pair has a score above 20, and the two words are picked again.
- One input takes two or more picks (continuous typing). This counts twice from the first use, also with a score of 20 or less.

## Reproduction and evidence

- Pairs: a test takes the same two words 23 times. Without the repair, uses 21, 22 and 23 give 2, 4 and 6.
- Continuous typing: a test types `su3cl4`, takes 妳 and then 號, and gives each pick to the learning as the keyboard does. Without the repair, use 1 gives 2 on an iOS simulator and on an Android emulator.

The continuous-typing case needs the model's search session; the tests run the real lime-core with a small table and model.

## Affected platforms

`lime7` on iOS and Android.

## Root cause

lime-core counts each input that ends with two or more picks, through its search session, or through LIME's `LdSearch` if a pick is not from the session. LIME counted the same text again in two places: the list of phrases from continuous typing, and the related-word learning for a pair above 20. For a pair above 20, the related-word learning sent the word itself and also returned the pair to the phrase list.

## Fix

- The related-word learning sends the joined word to lime-core and returns nothing (`SearchServer.swift`, `SearchServer.java`).
- `LdSearch` keeps the texts of the inputs with two or more picks that went into the learning. The phrase list and the pair learning each skip one use of such a text (`countedLdInputs`). lime-core is not changed.

## What stays the same

- A pair with a score of 20 or less counts as a pair only.
- A pair above 20 from two separate inputs is still learned as a phrase.
- Two words inside a longer input, such as the first two of three picks, are still learned as a pair and as a phrase, because lime-core counts only the whole input and its parts.
- With 自動學習新詞 off, only a phrase that lime-core already knows counts.
- The pair itself and single picks count as before.
- No feature is switched off, hidden or limited.

## Why no regression test found it

No test read the count in `ngram` after one use. The tests of the phrase list and of the pairs used a stand-in database, and the search tests did not pass the picks to those two paths as the keyboard does.

## Regression tests now

- iOS: `LdSearchTest/testAUseOfALearnedPairCountsThePhraseOneTime` and `LdSearchTest/testAContinuousInputCountsThePhraseOneTime`
- Android: `LdSearchTest#aUseOfALearnedPairCountsThePhraseOneTime` and `LdSearchTest#aContinuousInputCountsThePhraseOneTime`

All four failed without the repair and pass with it. The continuous tests cover picks from the session and a pick that is not from the session, with 自動學習新詞 on and off, up to 23 uses. `testLDWorkerLeavesNextPhraseAlone` and `testPostFinishInputCompletionIsLearningBarrierAndKeepsLearningResults` (iOS) also fail without the first repair. The Android test `test_3_7_2_11_learnRelatedPhrase_high_score_triggers_LD` checks that the joined word is sent one time.

## The full Android test run after the fix

The first full Android test run with the fix had 23 new failures. The fix does not lose learned words. All 23 were faults of the tests.

### Cause

None of the 23 is a fault of the product (class a). 19 expected the old double count (class b), and 4 do not depend on the fix (class c).

| Class | Tests | Count | Cause |
|---|---|---|---|
| b | `LDQPHostTest`, listed below | 17 | They expected 2 for one use: one input with two picks, or one pick for each of two words. |
| b | `LDQPRegressionTest`: `picksStayUntilTheInputEnds`, `bug20_workerLeavesNextPhraseAlone` | 2 | They expected two writes of 你好 for one use of the pair. |
| c | `RegressionTest`: `test_8_1_SoftKeyboardInputWithRealData`, `test_8_2_HardwareKeyboardInput` | 2 | `LimeDBTest` leaves two rows in `phonetic`. The class imported the table only if it was empty. The index error is the test reading a second candidate that is not there. |
| c | `IntegrationTestSearchServerDBServer/test_5_2_ImportFlowRelated`, `IntentHandlerTest/processSupportedFileIntents_showImportDialogInsteadOfUsingFilename` | 2 | An earlier class leaves the database in need of the first start. The tests did not wait for it, so LIME refused the import, as it does for a user. |

The 17 `LDQPHostTest` tests: `dictionaryMainScenarios`, `dictionaryPhraseTakesItsKeysAndFrontStays`, `endInputLearnsThePair`, `equalCodesAreSavedOnce`, `eten26ReadsTonesAndHasLD`, `etenKeepsSuffixAndSavesStandardKeys`, `ezFrontPickKeepsRest`, `hsuReadsTonesAndHasLD`, `learnedPhraseAppearsWithoutRestart`, `newKeyboardServiceLearnsThePicksThatAreLeft`, `openingLimeKeepsThePair`, `openingTheSettingsOfTheKeyboardKeepsThePair`, `otherKeyClosesPhrase`, `pickedReadingIsLearnedAndRecalled`, `repeatedPhraseRaisesScore`, `spaceTwicePicksFirstCandidate`, `tonedFrontPickKeepsSuffixAndSavesPhrase`.

The last four tests also fail in the same way with the commit before the fix, when they run in the same order. The test runner splits the tests over four emulators by their number. The new tests of #467 changed which classes run before these four.

### Why the run of the fix did not show it

Only the tests of #466 and #467 were run. The `LDQPHostTest` and `LDQPRegressionTest` tests, which have the count too, were not run, and no full Android run was made before the commit. The four tests that depend on the order pass when their class runs alone.

### Changes to the tests

- The expected counts are 1 for each use. `repeatedPhraseRaisesScore`, `otherKeyClosesPhrase` and `spaceTwicePicksFirstCandidate` also check that a second use of a phrase gives 2.
- `RegressionTest` imports 注音 if the table has no row for the key `1`.
- The search server test and the intent test wait for the first start. The search server test also checks that the related table is empty before the import.

The product code is not changed.

### Results

On an Android 15 emulator (arm64):

- The 23 tests: all pass.
- The order of the emulator with the two import failures, up to `IntentHandlerTest`: 167 of 168 pass. The other one is `fault14_importOfDefaultRelatedKeepsLearnedPairs`, which the full run already reports as not run.
- The order of the emulator with `RegressionTest`, up to that class: 342 of 343 pass. The other one is switched off in the source.
- The tests of #467: 3 of 3 pass.

On an iOS 27.3 simulator, the two tests of #467, `testLDWorkerLeavesNextPhraseAlone`, `testPostFinishInputCompletionIsLearningBarrierAndKeepsLearningResults` and `test_3_7_2_11`, `13` and `17`: 7 of 7 pass. The product code has the same paths as on Android, and no fault was found in them. In a first run with a load average above 300 on the computer, one wait of 10 seconds in `testAContinuousInputCountsThePhraseOneTime` ran out, and no count was wrong. It passed in 3 seconds later.

The full test suite was not run again.

## Still open

A test on a real phone. The tests give the picks to the learning as the keyboard code does, but do not run the keyboard itself.

## Known limits

- Counts that were already raised two times stay as they are.
- Tested on a simulator and an emulator, not on a real device.

