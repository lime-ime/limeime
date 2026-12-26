# Issue #278: The first space changes the list, so the second space picks another word

Issue: https://github.com/lime-ime/limeime/issues/278

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

In 注音 the first space after an input can be the first tone, and the second space picks. If no first tone is possible, the first space still changed the list. The user looks at 你, presses space twice and gets 農業.

## Reproduction and evidence

- 注音連打, `su`: 你 is first. After one space 農業 is first and 你 is about number 33.
- 注音連打, `sucl` and a space: 你好 stays first, but 你 is no longer in the list.
- Standard 注音 with 智慧組詞, `sucl` and a space: the built phrase becomes a phrase like 你蒿.
- `56 j4` and `56j4` with a space begin with 列, but `56j4` alone did that too. That part belongs to [#277](./%23277_ISSUE.md).
- The lists come from the released query with the released tables. An older build with the same behavior was captured on Android.

## Affected platforms

Android and iOS, LIME 6.1.38. 許氏 and 倚天 26 are not affected by the repair.

## Root cause

`LimeDB` treated each space as a tone key. With a space the input counts as "with tones", so another column and another order are used, although the table has no such reading. `makeRunTimeSuggestion` in `SearchServer` got the same input, so the built phrase changed too.

## Fix

- A space that is no first tone is ignored for the list, also if more keys follow (ee8523d8, 770dd031).
- The phrase that LIME builds follows the same rule (d64d0671, 12cc651f, 5f7eca58). Two of these commits repair faults that only the first of them caused and that were never in a release.
- A space after one syllable is the first tone if the table has a character for it. After several syllables every earlier syllable needs a tone or a space.
- The space still belongs to the input, so the second space picks as before.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test.** No test of 6.1.38 pressed the space key in 注音 and then compared the list with the one before. The tests with "space" in their name belong to English input and to the layout of the key.
- **The search was tested only with made-up tables**, without the question which readings exist.
- The pick by the second space was not tested on the keyboard at all.

## Regression tests now

- Android: `spaceKeepsTheOrder`, `spaceThatIsNoToneKeepsTheList`, `spaceKeepsTheRuntimePhrase`; keyboard `spaceTwicePicksFirstCandidate`, `fastSpacesPickHighlightedCandidate`, `spaceKeepsRuntimePhrase`.
- iOS: `testDictionarySpaceKeepsTheOrder`, `testDictionarySpaceThatIsNoToneKeepsTheList`, `testDictionarySpaceKeepsTheRuntimePhrase`; keyboard `testSpaceTwicePicksFirstCandidate`, `testFastSpacesPickHighlightedCandidate`, `testSpaceKeepsRuntimePhrase`.

They failed on earlier states of the branch without these repairs. They did not run on 6.1.38.

They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub, the iOS half has not finished there yet.

## Verification done and still open

Confirmed:

- The changed lists: the released search with the released tables.
- The repair: tests on an Android 15 emulator, on GitHub (Android) and on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- The new tests on the code of 6.1.38 itself. They failed on earlier states of the branch without the repair.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

- `sucl w` is the same as `suclw`. For such an input the phrase of the first two syllables is further down the list, as before.
- A first tone without its key can join two syllables: `5ul4` is one syllable, `5 ul4` is 只要.
