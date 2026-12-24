# Issue #275: Repeated continuous typing does not raise the score, counts twice or is not learned

Issue: https://github.com/lime-ime/limeime/issues/275

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

A phrase that is typed often should move up. This failed in several ways:

1. Android: learning the same phrase again did not raise its score. It stayed at 1.
2. One bad phrase stopped the learning of the phrases after it (Android).
3. iOS: the same input a second time was answered from the cache. The built phrase was then not known, and picking it saved nothing.
4. 一五 has the same code for continuous and quick typing (`uj`), so its first use counted twice.
5. Android: sorting the candidates also changed the scores in the cache.
6. iOS: a learned phrase could not become the start of a longer one. `suclwu0` with a learned 你好 gave only 你好 and 你.
7. A pick could lower a saved score, or change it in another table.

## Reproduction and evidence

- Android, 注音連打: let LIME learn 你好 three times. The score in the table editor stays at 1. Repaired: it grows each time.
- iOS: type the same two syllables twice and pick the built phrase the second time. Released code: nothing is saved.
- Bugs 1, 7, 13, 15, 18 and 23 in `docs/LDQP_REGRESSION_GATE.md` failed on the released code on the platform that they belong to. On Android bug 1 hid bug 15, so 15 was proved there by taking back only its own repair. Point 7 was found in the review of the branch and was not run on 6.1.38.

## Affected platforms

Points 1, 2 and 5: Android. Points 3 and 6: iOS. Points 4 and 7: both. LIME 6.1.38.

## Root cause

- `addOrUpdateMappingRecord` in Android `LimeDB.java` read the existing row without its `_id`, so the update found no row.
- The phrase loop of `learnLDPhrase` had no protection for one phrase, so an exception ended all.
- iOS `SearchServer.swift` returned a cached list before the list of built phrases was filled.
- Both codes were written without a comparison.
- `makeRunTimeSuggestion` on Android changed the row objects of the cache. On iOS it left out rows with frequency 0, and a learned row has no frequency.

## Fix

- The update uses the row number (321c56b2). Equal codes are written once (32a2db98, 321c56b2).
- iOS fills the list of built phrases for a cached list too, and learned phrases can start a longer one (9f73b5d8).
- Android sorts copies (273c2de9). A pick never lowers a score and writes only to its own table (dc8ce94b).
- The same faulty check on iOS also ignored phrases of the dictionary without a score. A user sees that differently (a wrong first candidate), so it has its own report, [#287](./%23287_ISSUE.md). One repair covers both.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **A test existed but checked the wrong thing.** Android `LimeDBTest/testLimeDBAddOrUpdateMappingRecord` called the update for an existing row and then compared the number of rows. The number was right. It did not read the score, which was wrong. This one line would have found point 1.
- **iOS: tests existed by name but checked nothing.** See [#273](./%23273_ISSUE.md): the iOS tests of learning contain only `XCTAssertTrue(true)`.
- **Made-up data.** See [#273](./%23273_ISSUE.md): the Android tests used replacement databases with made-up codes and never typed on the keyboard. We found no test for a word like 一五 with two equal codes.
- **Repetition was not tested.** Points 1, 3 and 6 need the same input a second time, in the same process. We found no test that did this.

## Regression tests now

- Android: `LimeDBTest/testLimeDBAddOrUpdateMappingRecord` now reads the score too, `repeatedPhraseRaisesScore`, `equalCodesAreSavedOnce`, `bug18_rankingKeepsCachedBaseScores`, `runtimePickKeepsHigherScore`, `addScoreNeverLowersSavedScore`.
- iOS: `testRepeatedInputStillLearns`, `testEqualCodesAreSavedOnce`, `testLearnedPhraseExtends`, `testRepeatedPhraseRaisesScore`, `testRuntimePickKeepsHigherScore`, `testLDPickNeverLowersSavedScore`.

They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub, the iOS half has not finished there yet.

## Verification done and still open

Confirmed:

- Points 1 to 6: the tests failed on the released code on the platform that they belong to, and pass with the repair.
- The repair: the gate passed on an Android 15 emulator, on GitHub (Android) and on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- Point 7 on 6.1.38. It is read in the code.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

Scores that did not grow in the past are not repaired afterwards. They grow from the next use on.
