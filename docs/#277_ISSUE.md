# Issue #277: 注音連打 ignores typed tones, so 56j4 shows 列 first and 植 is missing

Issue: https://github.com/lime-ime/limeime/issues/277

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

With the 注音連打 table, a word of two syllables with tones shows characters that contradict the tones first. The right word is far down the list and the character of the first syllable is missing, so the user cannot take the word character by character.

## Reproduction and evidence

- 注音連打, type `56j4`. Released search with the released table: 列 諸 诸 豬 猪 朱 珠. 植物 is number 52, 植 is not in the list of 131 rows.
- The standard 注音 table has no phrases. It gives 列 first as well.
- Captures of an older build with the same behavior exist for Android and iOS, and captures of the repaired keyboard for both.

## Affected platforms

Android and iOS, LIME 6.1.38.

## Root cause

In `LimeDB` (Android `getMappingByCode` and the code around line 2063 of 6.1.38, iOS `LimeDB.swift` around line 1223) a tone that is not the last key, or an input of more than four keys, removes all tones. The rest `5j` is then searched as an input without tones. The order of the result knows nothing about the typed tones, and thousands of rows for ㄓㄨ push out the characters of ㄓˊ.

The tones have been removed in this way for a long time. The fault became important with the 注音連打 table, because it has many phrases for each short code.

## Fix

- With a typed tone the order is now: up to three phrases that match every typed tone, five characters of the first syllable, the other matching phrases, the other characters, and last the rows that contradict a tone (e861f98a, on both platforms).
- Input without tones keeps its order. A single syllable keeps its list.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **The table was never used in a test.** No unit or instrumentation test of 6.1.38 searched in the 注音連打 table.
- **The data of the other tests was too small.** A test with five rows cannot show that thousands of rows hide the right one.
- **No test had a tone between two syllables.** The tests used single syllables, or codes without tones.
- This is also why the first version of our own gate did not find it: it used a small table too. The fault was found by typing 植物 in daily use.

## Regression tests now

- Android `LDQPDictionaryTest`: `typedTonesDecideTheOrder`, `frontCharacterStaysForEverySyllableShape`, `tonelessInputAndScoresKeepTheirOrder`; keyboard `dictionaryPhraseTakesItsKeysAndFrontStays`.
- iOS `LimeDBTest`: `testDictionaryTypedTonesDecideTheOrder`, `testDictionaryFrontCharacterStaysForEverySyllableShape`, `testDictionaryTonelessInputAndScoresKeepTheirOrder`; keyboard `testDictionaryPhraseTakesItsKeysAndFrontStays`.

They use the complete table of the repository. The search tests failed on an earlier state of the branch without this repair. They did not run on 6.1.38; there the wrong order was shown by running the released query.

They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub, the iOS half has not finished there yet.

## Verification done and still open

Confirmed:

- The wrong order and the missing 植: the released search with the released table.
- The repair: tests and pictures on an Android 15 emulator, on GitHub (Android) and on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- The new tests on the code of 6.1.38 itself. They failed on earlier states of the branch without the repair.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

- 許氏 and 倚天 26 keep their own order.
- With 建議字顯示數量 set to 0 only exact words are searched, so neither 植物 nor 植 is offered.
