# Issue #363: a word can appear twice in the list after a picked word

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/363
- State: **confirmed in LIME 6.1.38, by running the query on the released table and in the keyboard; repaired in pull request #367, which is merged; not in a release yet**
- Repair: commit `b41391b7`
- Classification: display error. No data of the user is lost.
- Affected release: LIME 6.1.38. Older releases were not checked.
- Platforms: iOS and Android
- Last reconciled: 2026-12-25

## Problem statement

After a pick, LIME lists the words that often follow. If the picked word has two or more characters, LIME reads the words after the full word and also the words after its last character. A word that follows both is listed twice. A pair that is twice in the table is listed twice too, also after a single character.

## Evidence

The query of 6.1.38 was run on the table that 6.1.38 brings (64,326 pairs, the same on both platforms), with the limit of the first page, 15:

| Picked | Learned before | List |
|---|---|---|
| 咖 | nothing | 啡 啡館 啡廳 啡因 哩 啡色 啡豆 啡店 啡園 哩鱔魚堡 **啡** 啡杯 啡屋 啡座 啡樹 |
| 哺 | nothing | 乳類 乳動物 育 乳 乳類動物 幼 育率 **乳** |
| 大學 | 大學 + 生 | 生 **生** 校 習 者 童 術 會 問 位 期 歷 員 雜費 界 |
| 今天 | 今天 + 氣 | 氣 下 **氣** 空 地 然 堂 文 使 上 天 文學 真 生 才 |

- That table has only single characters as the first word. So the first form, the full word and its last character, needs a learned pair in 6.1.38.
- 12 pairs are twice in that table: 上 (two phrases), 咖啡, 哺乳, 回來, 回扣, 強制, 百年樹木, 監察院長, 職等, 致命, 西敏寺.
- The keyboard of LIME 6.1.38 was run on 25 December 2026, with the released table and without any learned word. After 咖 was picked, the full list has 啡 twice, on Android and on the iPhone. With the merged code it is there once, also with a table that has the pair twice.

The next version brings a new table that also has pairs with longer first words. There the fault shows without any learning: for 1,951 of 9,737 longer words, a word was twice among the first 8. The new table has no pair twice.

## Root cause

- Android: `LimeDB.getRelatedPhrase`. iOS: `LimeDB.getRelatedMappings`, used by `SearchServer.getRelatedByWord`. Both read `pword = ? OR pword = ?` and list every row.
- Android had a `GROUP BY` against equal words once. It was removed because it changed the order.

## Fix

- Each word is listed once, in its first place. The order of the query is unchanged.
- The limit of 15 or 210 counts different words now, so the list does not get shorter. The query has no limit any more, and reading stops when enough words are there.
- Android: a pair without a second word is not listed. A missing pair of brackets let it through after longer words.

Which pair stays: the pair of the full word, because it always comes first in the order. This is also so if the user has learned only the pair of the last character. The word then stands no later than before.

- When LIME learns the pair of two picked words, it saves it under the full first word. So the pair that is shown is the one that rises.
- On Android a pick also raises the pair that is shown. iOS does not learn a suggestion that is picked after a typed word. That is another fault with its own issue.
- Neither keyboard can delete a suggestion. On the page of the related words every pair has its own row with its first word, and that stays so. If the user deletes 有些 + 人 there, 人 is still listed after 有些, once and further back, because 些 + 人 is still there.

## Android: an emoji twice

LIME for Android adds the emoji of a typed word to the list of candidates. If the table of the user has the same emoji, it was listed twice. iOS leaves it out in this case. Android now does the same, also in the list of English words: the emoji stays in the place that the table gives it. This is a small repair without its own issue, in its own commit. It was found by reading the code.

## Speed

Measured with SQLite on a Mac for the largest group, 621 rows: 0.10 ms before and 0.16 ms now for 15 words, 0.28 ms before and 0.49 ms now for 210. It was not measured on a phone. The query does not run on the main thread.

## Why no regression test found it

- iOS: `testRuntimeRelatedLookupMatchesFullCommittedWordThenLastCharacter` has different second words for the full word and for the last character.
- Android: the tests of `getRelatedPhrase` only check that there is a list.

## Regression tests now

- Android: `LimeDBTest.relatedWordIsListedOnceWithTheFullWord`
- iOS: `LimeDBTest.testRelatedWordIsListedOnceWithTheFullWord`
- Android, for the emoji: `LIMEServiceTest.emojiThatTheTableHasIsListedOnce`

The first two check the pairs and their order, 15 words on the first page, a pair that is twice in the table, the learned pair, and the list after a deletion. All three are in the required list of the gate.

## Results

Both runs used #367 (`1bc68eb5`), on an iPhone simulator with iOS 18.1 and on an Android emulator.

| Test | Old code | Repaired code |
|---|---|---|
| `testRelatedWordIsListedOnceWithTheFullWord` (iOS) | fails, for example 21 words instead of 20 | passes |
| `relatedWordIsListedOnceWithTheFullWord` (Android) | fails | passes |
| `emojiThatTheTableHasIsListedOnce` (Android) | fails, 😀 is listed twice | passes |

The old code is the branch of #367 (`1bc68eb5`) without the repairs of #363, #364, #365 and the emoji on Android.

- The complete iPhone unit suite with the repairs: 1,420 passed, 5 skipped, no failure. All 214 required tests passed. The 5 skipped tests are older ones that switch themselves off.
- Android with the repairs: all 20 required tests on the computer and all 214 on the emulator passed.

## Still open

- [x] Run the three tests on the old and on the repaired code.
- [x] The gate of #367 on GitHub passes on `1bc68eb5`. Android: 20 of 20 on the computer, 214 of 214 on the emulator, 30 of 30 with the real keyboard. iOS: 214 of 214, and 27 of 27 with the real keyboard.
- [x] Merge.
- [ ] Release.
