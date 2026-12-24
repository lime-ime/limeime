# Issue #279: A corrected tone is ignored: cl6 and then 3 shows 蒿 before 好

Issue: https://github.com/lime-ime/limeime/issues/279

## Current status

The repair comes in the same pull request as this report. It is not in a release yet.

## Problem statement

A user who types a wrong tone and then the right one expects that the last tone counts. LIME ignores both tones, so the right character is far behind.

## Reproduction and evidence

- `cl3`: 好 is first. `cl6`: 號 is first. `cl63` and `cl33`: 蒿 嚆 薅 䜰, and 好 is number 5. The result is the same with 注音 and 注音連打.
- `2k37`: 嘚 before 的.
- Pictures from both platforms exist.

## Affected platforms

Android and iOS, LIME 6.1.38. 許氏 and 倚天 26 are not changed by the repair.

## Root cause

`getMappingByCode` in `LimeDB` (both platforms) keeps a tone only if it is the last key of one normal syllable. Two tones make the input longer than that, so all tones are removed.

## Fix

- Of several tones in a row the last one counts, if the syllable has a character with it (24f671a0, d47ded35, c9e9cc1b, `LimeDB.lastTones`). Otherwise the list stays as it was, for example for `su37`.
- The search, the built phrase and the pick use the same rule. A pick still takes all typed keys.
- Of 934 inputs with two tones that make no sense, about 50 give another list than before with 智慧組詞 on.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test** for an input with two tones. We found no test of 6.1.38 that types a wrong tone and then the right one.
- **The tests with a tone used correct inputs only.**

## Regression tests now

- Android: `LDQPDictionaryTest/lastToneCounts`, keyboard `LDQPHostTest/lastToneCounts`, `PhraseLearningTest/pickTakesReplacedTones`.
- iOS: `LimeDBTest/testDictionaryLastToneCounts`, keyboard `LDQPHostUITest/testLastToneCounts`.

The test of the search failed on the old code and passes on the new, in runs on an Android emulator and an iOS 18.1 simulator. They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- The fault: the tests fail on the old code on an Android emulator and an iOS 18.1 simulator.
- The repair: the same tests pass there, with pictures.

Still needs a test:

- iOS 26 and 27.
- A real phone.

## Known limits

- The order of the keys counts, not the wish of the user: `cl36` gives 號.
- The wrong tone stays visible in the reading until the pick.
