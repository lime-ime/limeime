# Issue #287: iOS builds a wrong phrase before a word that the table has

Issue: https://github.com/lime-ime/limeime/issues/287

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

With 智慧組詞 on, iOS shows a phrase that it built itself before a word that the table has for the same keys, if that word has no score. Android is right.

## Reproduction and evidence

- 注音連打, 智慧組詞 on, `rup wu0`: 今提 before 今天.
- 注音連打, `suclcl`: the phrase 你好 is not used as a start. After the repair LIME can build on it.
- 倉頡, `aabt`: 昌月 before 㬈.
- Captures of the iOS keyboard before and after the repair exist.

## Affected platforms

iOS only, LIME 6.1.38. 智慧組詞 must be on. See also [#284](./%23284_ISSUE.md) about the default of that setting.

## Root cause

`makeRunTimeSuggestion` in `LimeIME-iOS/Shared/Search/SearchServer.swift` had `guard em.baseScore > 0` for the exact rows. A row without a frequency was left out. Every phrase of 注音連打 has score 0 and frequency 0. Android raises such a row to the lowest score.

The same line caused a part of [#275](./%23275_ISSUE.md) (a learned phrase could not start a longer one). One repair covers both, and each has its own tests. The first repair allowed only rows with a user score, so rows of the table without any score needed this second one.

## Fix

- The guard is removed; a row without a score counts with the lowest score (e09f68b0). This is the rule of Android.
- A test for 倉頡 was added (1cf112e0).
- The order of built phrases against each other is unchanged.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **It ran on one platform only.** Android has tests of `makeRunTimeSuggestion` (`test_3_2_1_...`), and Android did not have the fault. No test compared both platforms with the same keys.
- **The iOS tests of this function check nothing.** 13 of the 16 iOS tests with `makeRunTimeSuggestion` in their name contain only `XCTAssertTrue(true)`. Comments beside them say that the Android tests could not be carried over. They count as passed. The other three do not cover a row without a score.
- **No test with the real table.** A row with score 0 and frequency 0 is the normal case in 注音連打, but no test used that table.

## Regression tests now

iOS `LimeDBTest/testDictionaryPhraseWithoutScoreStartsAPhrase` and `testDictionaryCharacterWithoutScoreComesFirst`, with the complete tables. Both failed on states of the branch without the repair. Android `spaceKeepsTheRuntimePhrase` and `characterWithoutScoreComesFirst` protect the right behavior there.

They run in the LDQP gate on GitHub for pull requests. The iOS half has not finished on GitHub yet.

## Verification done and still open

Confirmed:

- The wrong phrase: captures of the iOS keyboard from before the repair, and tests that failed on states of the branch without it.
- The repair: tests on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- A build of 6.1.38 itself. The cause is read in its code.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

With the standard 注音 table LIME can still build a phrase that is not a word, because that table has no phrases.
