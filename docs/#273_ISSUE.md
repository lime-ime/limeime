# Issue #273: A pick deletes the keys after it, or the picked word is inserted twice

Issue: https://github.com/lime-ime/limeime/issues/273

## Current status

The repair was merged with pull request #276. It is not in a release yet. The issue itself was reported from a review of the code and confirmed on both platforms.

## Problem statement

A user of 注音 with several syllables types all keys first and then picks the first character (a front pick). LIME removed more keys than the picked word needs, or kept the old candidates. The user loses typed keys or gets a word twice.

This report covers every way in which a front pick took the wrong number of keys or showed the old list:

1. `su3cl3`, pick 你: `cl3` disappears. `suc`, pick 你: `c` disappears.
2. `suclwu0`, pick 你: 你好 stays in the list. Picking it writes 你 twice.
3. `su3cl3`: 你 is not offered at all.
4. Backspace to an empty input does not close the open phrase, so the next word joins it.
5. `56j4` with 注音連打, pick 植物: `j4` stays, although the word used all keys.
6. `wu3m4cj`, pick 體育會: `j` stays.
7. 倚天 41 on iOS and Android: a built phrase deleted the keys after it. 輕鬆 (EZ) on Android: a front pick deleted the rest.
8. iOS only: if another word was committed just before, the pick of the first character kept the old candidates. After 你好, `smc9`, pick 女: 孩 never appears.

## Reproduction and evidence

- 注音連打 table, 智慧組詞 on. Type `su3cl3` and pick 你. Expected: 你 is written, `cl3` stays, and 好 is the first candidate.
- Released code on an Android 15 emulator and iOS simulators: the field contains only 你.
- The iOS case 8 needs a committed word first, so a test that starts with an empty field does not see it.
- The tests of bugs 3, 4, 10, 11 and 22 in `docs/LDQP_REGRESSION_GATE.md` failed on the released code (`1ec43469`, same code as 6.1.38 for this function), with the values given there. On Android the missing 你 (point 3) hid point 1, so point 1 was proved there by taking back only its own repair.
- The later points (5 to 8) were found by a review and by daily use of the repaired branch. Their tests ran on earlier states of the branch, not on 6.1.38. For 6.1.38 they are read in the code or, for point 5, seen in a run of the search with the released table.

## Affected platforms

Android and iOS, LIME 6.1.38. Point 7 (EZ) is Android only. Point 8 is iOS only. 許氏 and 倚天 26 have no continuous typing of this kind; there a pick takes the whole input.

## Root cause

- The number of keys that a pick takes was calculated from the code in the table, not from the typed keys. Tones and other keyboard layouts have a different length (`getRealCodeLength` and `commitTyped` on Android, `pickCandidateManually` on iOS).
- If the typed keys had tones, the search for the exact phrase replaced the search for the first syllable, so its characters were missing (`getMappingByCode` in `LimeDB`).
- The built phrases of the old input were kept after a pick (`bestSuggestionStack` and the lists beside it in `SearchServer`).
- Point 8: `updateRelatedPhrase` in `KeyboardViewController.swift` started the search for related words even with keys left. That search took the number of the running candidate search, whose result was then thrown away. Android already asked only with an empty input.

## Fix

- A pick takes exactly the typed keys of its syllables, on every layout (321c56b2, 9f73b5d8, 32a2db98, dc8ce94b, e861f98a, ee8523d8).
- The first character stays in the list for each form of the input (a4dd0344, e861f98a).
- A pick, a cancelled input, Backspace to empty and a key that is no root close the old lists or the open phrase (9f73b5d8, dc8ce94b).
- iOS asks for related words only with an empty input (d699f02e).
- Unchanged: 許氏 and 倚天 26 still take the whole input.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test of the way of the user.** No test of 6.1.38 typed `su3cl3` or any other 注音 word of two syllables, picked the first character and read the field. The only tests with 注音 keys were a time measurement of single syllables and two codes in `RegressionTest` that were set by hand.
- **Tests existed, but they checked nothing.** The iOS tests of learning only looked complete: `test_3_7_3_2_learnLDPhrase_two_char_phrase`, `test_3_7_3_3_learnLDPhrase_phonetic_tone_stripped`, `test_3_7_3_4_learnLDPhrase_four_char_phrase` and `test_3_7_4_1` to `test_3_7_4_4` (`addLDPhrase`) contain only `XCTAssertTrue(true)`. In `SearchServerTest.swift` 231 of 360 tests are like that. They count as passed and check nothing. `test_3_2_3_3_getRealCodeLength_runtime_phrase_learning`, the test nearest to this bug, is one of them.
- **Tests existed, but with made-up data and only for a part.** The Android tests of the same name (`SearchServerTest`, `test_3_7_3_1` to `test_3_7_3_10` and `test_3_7_4_1` to `test_3_7_4_4`) used replacement databases with made-up codes such as "ap" for 蘋 and "go" for 果. No test typed on the keyboard, and none used the 注音 or 注音連打 table. With "ap" and "go" the code in the table and the typed keys have the same length, so the fault cannot appear.
- **The tables of the tests were too small.** 植物 and the missing first character need thousands of rows that push others out of the list.
- **Ending an input was not tested** after a front pick, and on iOS never with a word committed before.

## Regression tests now

Each platform has keyboard tests that touch keys and candidates in another app (`LDQPHostUITest`, `LDQPHostTest`) and tests of the search with the complete 注音連打 table. The most important ones:

- Android: `tonedFrontPickKeepsSuffixAndSavesPhrase`, `shortSuffixSurvivesFrontPick`, `frontPickDropsRuntimeHistory`, `backspaceToEmptyClosesPhrase`, `etenRuntimePhraseKeepsLaterKeys`, `ezFrontPickKeepsRest`, `dictionaryPhraseTakesItsKeysAndFrontStays`, `phraseTakesEveryPrefixOfItsKeys`.
- iOS: `testTonedFrontPickKeepsSuffixAndSavesPhrase`, `testShortSuffixSurvivesFrontPick`, `testFrontPickDropsRuntimeHistory`, `testBackspaceToEmptyClosesPhrase`, `testEtenRuntimePhraseKeepsLaterKeys`, `testFrontPickAfterCommitSearchesTheRest`, `testDictionaryMainScenarios`.

They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub, the iOS half has not finished there yet.

## Verification done and still open

Confirmed:

- Points 1 to 4: the tests failed on the released code and pass with the repair.
- Point 5: the released search with the released table gives the wrong order and leaves no way to pick 植.
- The repair of all points: the gate passed on an Android 15 emulator, on GitHub (Android) and on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- Points 5 to 8 on a build of 6.1.38. For 6 to 8 the cause is read in its code.
- A physical keyboard and landscape.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

- A first tone that is typed without its key can join two syllables: `5ul4` does not offer 只要. With a space for the first tone it does.
- With 建議字顯示數量 set to 0, only exact words are searched, so the first character is not offered for a longer input.
