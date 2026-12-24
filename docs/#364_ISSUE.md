# Issue #364: iOS does not learn a suggestion that is picked after a typed word

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/364
- State: **confirmed by running the shared iOS code as a Mac program, and then on a simulator; repaired in pull request #367, which is merged; not in a release yet**
- Repair: commit `298d1c3a`
- Classification: missing learning, and wrong entries among the related words. No data of the user is lost.
- Affected release: LIME 6.1.38, by reading its code. Older releases were not checked.
- Platforms: iOS. Android does not change.
- Related: [#363](./%23363_ISSUE.md), a word that is twice in the same list
- Last reconciled: 2026-12-25

## Problem statement

After a pick, LIME lists words that often follow. If the user typed a word and picked one of these suggestions, iOS learned nothing, so the suggestion never moved to the front. If the user picked a suggestion and then sent typed keys as they are, iOS saved the suggestion and the keys as a pair, and later suggested the keys.

## Root cause

- `SearchServer.learnRelatedPhrase` checks the type of both words. For "is a suggestion" it tested the first word instead of the second. The code was a copy of an old mistake of Android. Android has corrected it since 6.1.38.
- Android also raises the shown pair at the pick, in `LimeDB.addScore`. iOS did not have this step: suggestions have no row number there, and only rows with a number were raised.

## What each platform learns

The table has 甲乙 + 丙, 乙 + 丁 and 丙 + 戊, each with score 5. The iOS columns come from running the tests. The Android column is what the Android test expects, and this test passes.

| Picks | iOS before | Android, and iOS now |
|---|---|---|
| typed 甲乙, suggestion 丙 | nothing | 甲乙丙 +1 at the pick, +1 at the end |
| typed 甲乙, suggestion 丁 (from the last character 乙) | nothing | 乙丁 +1 at the pick, 甲乙丁 new at the end |
| typed 甲乙, suggestion 丙, suggestion 戊 | 丙戊 +1 at the end | 甲乙丙 and 丙戊, each +1 at the pick and +1 at the end |
| only suggestion 丙 | nothing | 甲乙丙 +1 at the pick |
| suggestion 丙, typed 己 | 丙己 new at the end | 甲乙丙 +1 at the pick, 丙己 new at the end |
| suggestion 丙, typed keys cl | 丙cl new at the end | 甲乙丙 +1 at the pick |
| typed 甲乙, typed 丙 | 甲乙丙 +1 at the end | the same |
| typed 甲乙, typed 己 | 甲乙己 new at the end | the same |
| typed 甲乙, typed keys cl | nothing | the same |
| 啟動自建關聯字 off: typed 甲乙, suggestion 丙 | nothing | 甲乙丙 +1 at the pick |
| 啟動自建關聯字 off: typed 甲乙, typed 丙 | nothing | the same |

"At the end" is when the keyboard closes on iOS, and when the input in a field ends on Android.

## Fix

- The type check tests the second word, with the same types as Android.
- A picked suggestion raises the shown pair at once. The two words decide, not a row number. A pair that is no longer in the table is not added by this step. If a pair is twice in the table, the shown one rises.
- The change goes to the app in the same way as every other learned pair.

## Consequences

- After a suggestion, iOS no longer saves an English suggestion or a phrase that LIME only put together, just like the typed keys. This comes from reading the code. The test covers the typed keys.
- A suggestion after a typed word counts twice, as on Android. With 自動學習新詞, LIME makes a new word when a pair is above 20 at the end of an input. For a pair with score 0 that is the 11th time.
- With 啟動自建關聯字 off, a pick still raises an existing pair, as on Android and as in the table of the input method.
- Pairs of a word and keys that iOS saved before are not deleted. The user can delete them on the page 關聯字管理.

## Differences that stay

These come from reading the code and were not changed:

- iOS saves an emoji after a word as a pair. Android leaves out most emoji.
- iOS can make a pair of the last word in one field and the first word in the next one, if the keyboard stays open.

## Why no regression test found it

On iOS, the tests for this learning (`test_3_7_2_1` and the following ones) had only names and no content. `testPickedRelatedWordRaisesNoWordOfTheInputMethod` checks only that no word of the input method rises.

## Regression tests now

- iOS: `DataSafetyTest.testLearnedPairsOfEveryKindOfPick`, all cases of the table and what goes to the app
- iOS: `DataSafetyTest.testPickedSuggestionRaisesOnlyTheShownPair`, a pair that is twice in the table and a pair that is gone
- Android: `DataSafetyTest.learnedPairsOfEveryKindOfPick`, the same table as a control

All three are in the required list of the gate. Both iOS tests ran as a Mac program with the shared code: 16 of 25 checks failed before the repair, and none after it.

## Results

Both runs used #367 (`1bc68eb5`), on an iPhone simulator with iOS 18.1 and on an Android emulator.

| Test | Old code | Repaired code |
|---|---|---|
| `testLearnedPairsOfEveryKindOfPick` (iOS) | 15 checks fail | passes |
| `testPickedSuggestionRaisesOnlyTheShownPair` (iOS) | 2 checks fail | passes |
| `learnedPairsOfEveryKindOfPick` (Android, control) | passes | passes |

The old code is the branch of #367 (`1bc68eb5`) without the repairs of #363, #364, #365 and the emoji on Android. LIME 6.1.38 itself was not run.

- The complete iPhone unit suite with the repairs: 1,420 passed, 5 skipped, no failure. All 214 required tests passed. The 5 skipped tests are older ones that switch themselves off.
- Android with the repairs: all 20 required tests on the computer and all 214 on the emulator passed.

## Still open

- [x] Run the iOS tests on a simulator, before and after the repair.
- [x] Run the Android test.
- [x] The gate of #367 on GitHub passes on `1bc68eb5`. Android: 20 of 20 on the computer, 214 of 214 on the emulator, 30 of 30 with the real keyboard. iOS: 214 of 214, and 27 of 27 with the real keyboard.
- [ ] Merge and release.
