# Issue #288: The first built phrase depends on the typing speed

Issue: https://github.com/lime-ime/limeime/issues/288

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

If two built phrases have the same score, the order depended on which intermediate inputs were searched. A fast typist skips some of them and gets another first candidate for the same keys.

## Reproduction and evidence

- The test gives 你 and 尼 the same score for `su` and compares the complete input typed key by key with the input searched in one step.
- Released code (`1ec43469`): 尼好 is first in the fast case, 你好 in the slow case. The test failed there on both platforms.
- With the real tables it needs two characters with equal scores, so a user cannot cause it with every word. We have no report of it from a user.

## Affected platforms

Android and iOS, LIME 6.1.38, with 智慧組詞 on.

## Root cause

`makeRunTimeSuggestion` in `SearchServer` (both platforms) replaced the best phrase also if the new one had the same score. The last one won, and which one is last depends on the searches that ran before.

## Fix

On equal scores the phrase with the better first character stays (273c2de9). Phrases with different scores keep their order.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **The fault needs a certain time order.** The tests searched each input once, always in the same way.
- **It was tested only in part.** Some Android tests of `makeRunTimeSuggestion` have rows with equal scores, but none compares the same input with and without the searches in between.
- **On iOS 13 of the 16 tests of this function are empty** (`XCTAssertTrue(true)`).

## Regression tests now

Android `LDQPRegressionTest/tiedPhrasesKeepBestFrontAtAnyTypingSpeed`, iOS `SearchServerTest/testLDTiedPhrasesKeepBestFrontAtAnyTypingSpeed`. Both failed on the released code and pass now.

They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub, the iOS half has not finished there yet.

## Verification done and still open

Confirmed:

- The fault: the tests fail on the released code on both platforms.
- The repair: they pass on an Android 15 emulator, on GitHub (Android) and on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- A case that a user can see with a real table. The test uses made-up rows.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

The test controls the order of the searches in the search class. No test types on the keyboard at different speeds for this case.
