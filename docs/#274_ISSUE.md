# Issue #274: Continuous and quick typing save a wrong reading or an incomplete phrase

Issue: https://github.com/lime-ime/limeime/issues/274

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

LIME saves a phrase when the user picks its characters one after the other. The saved code was sometimes wrong. The user sees it later: the phrase cannot be found with its own keys, or it appears for other keys.

1. 女 + 孩 was saved as `bjc9` / `bc` (the other reading of 女), not as `smc9` / `sc`.
2. If one character had no code in the table, a shorter code was saved for the whole word, for example `sucl` for 你好天.
3. On other keyboard layouts the typed keys were saved instead of the standard keys (倚天: `ne3hz3`), so no other layout found the phrase.
4. The typed tones were saved for built phrases, although the search removes them. The phrase was then not found.
5. The next word joined a phrase that was already finished, for example 你你好.
6. After a change of the input method, the phrase was saved in the new table.

## Reproduction and evidence

- 注音連打, 智慧組詞 on: type `smc9`, pick 女, pick 孩, end the input. Then type `sc` or `smc9`.
- Released code: `bjc9` and `bc` are saved. Repaired: `smc9` and `sc`.
- Results for the bugs 2, 5, 6, 8, 9, 12, 14, 17, 20, 21 and B are in `docs/LDQP_REGRESSION_GATE.md`. On Android all of them except 14 failed on the released code. On iOS all except 12 (in part), 17 and 21 failed. The exceptions do not exist on that platform or are intended, as the table says.
- Wrong phrases that are already saved stay in the table of the user. The repair does not search for them.

## Affected platforms

Android and iOS, LIME 6.1.38. The null code that stopped the learning (17) and the missing check of the second word (21) are Android only. The tone keys of 許氏 and 倚天 26 (14) are iOS only.

## Root cause

- `learnLDPhrase` in `SearchServer` asked the table for a code of the word again and took the first answer, not the reading that the user had picked.
- A missing or an empty code did not stop the phrase. On Android it could also end the learning thread.
- `makeRunTimeSuggestion` and the pick saved the typed keys, before the change to standard keys and with tones.
- The list of the open phrase had no table with it, and the learning thread used the same list as the keyboard. A new input could change it while it was saved.

## Fix

- The picked reading is saved. An incomplete phrase is left out completely, and the next one is still learned (321c56b2, 9f73b5d8).
- One standard code without tones is saved, independent of the layout (1fc4342f, 4fe3c07d, 9f73b5d8, e8073a1e).
- A phrase keeps its own table and its own copy of the list (32a2db98, 273c2de9).
- Unchanged: 許氏 and 倚天 26 do not learn phrases in this way. The second word keeps its weaker check on iOS on purpose.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **iOS: tests existed by name but checked nothing.** See [#273](./%23273_ISSUE.md): the iOS tests of learning contain only `XCTAssertTrue(true)`.
- **Android: tests existed, but with made-up data.** See [#273](./%23273_ISSUE.md): the Android tests used replacement databases with made-up codes and never typed on the keyboard. There each character has exactly one reading, but this bug needs one with two, such as 女. `test_3_7_3_7_learnLDPhrase_reverse_lookup_failures` and `test_3_7_3_9` did test a failed lookup, but with one phrase at a time, so nobody saw that the next phrase was lost.
- **Only a part was tested.** The Android tests called the learning function directly and looked at what the replacement database got. No test typed, picked and then read the saved rows of a real table. The test nearest to that, `RegressionTest/test_8_4_3_LearnLDPhraseReverseLookup`, ends with `assertTrue("Reverse lookup completed", true)`, which cannot fail.
- **Other layouts were not tested.** The iOS test of 許氏 and 倚天 (`test_3_5_6_1_checkPhoneticKeyboardSetting...`) is an empty one too.
- **The learning runs on its own thread.** The faults with the shared list need a second input while the first one is saved.

## Regression tests now

- Android: `pickedReadingIsLearnedAndRecalled`, `bugs5to7_incompleteLookupSkipsOnlyItsPhrase`, `etenKeepsSuffixAndSavesStandardKeys`, `runtimePhraseIsFoundByBothSpellings`, `bug17_finishWorkerSkipsNullCodeAndLearnsNext`, `bug20_workerLeavesNextPhraseAlone`, `bug21_typedCodeIsNoSecondWord`, `phraseStaysInItsTable`.
- iOS: `testPickedReadingIsLearnedAndRecalledCold`, `testLDRejectsMissingOrEmptyLookupAndContinues`, `testLDLayouts`, `testRuntimePhraseIsFoundByBothSpellings`, `testLDWorkerLeavesNextPhraseAlone`, `testLDPhraseStaysInItsTable`.

The keyboard tests read the saved rows after typing. They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub, the iOS half has not finished there yet.

## Verification done and still open

Confirmed:

- Points 1 to 6: the tests failed on the released code on at least one platform and pass with the repair.
- The repair: the gate passed on an Android 15 emulator, on GitHub (Android) and on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

- Phrases with a wrong code that a user already has stay. They can be deleted in the table editor.
- Picking a phrase that LIME built saves only the full code, not the quick code. This was so before and is not decided yet.
