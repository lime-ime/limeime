# Issue #342: the candidate bar shows emoji of the first character before those of the whole word

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/342
- State: **confirmed defect; repaired with pull request #343, which is also in pull request #349, and tested on both platforms; not merged and not in a release yet**
- Classification: wrong order of the emoji in the candidate bar
- Affected release: LIME 6.1.38; the order is there since 6.1.12
- Platforms: Android and iOS
- Related: #29 (Emoji的缺失和更新, closed) brought the search for the first character. #335 brings the 207 missing emoji, among them ❤️ ☀️ ✈️. This repair needs it. Design: `docs/EMOJI_DB_V2.md`
- Last reconciled: 2026-12-24

## Problem statement

For a Chinese word, LIME offers up to eight emoji in the candidate bar. It looks for the whole word and for its first character. Emoji that match only the first character could take all the places. For 飛機 the first emoji was 😘, because 飛 is in 飛吻, and ✈️ was not there.

## Reproduction and evidence

注音, the table phoneticcomplete, no emoji used yet. "Before" is the code with #335 and without this repair.

| Word | Keys | Before | After |
|---|---|---|---|
| 愛心 | 9vup | 🥰 😍 😘 😗 😳 💌 💘 💝 | 💓 ❤️ 🤎 🩶 🤍 🫰 🫶 🥰 |
| 太陽 | w9u; | 😎 😳 👵 🧑‍🚀 👨‍🚀 👩‍🚀 🫃 🫄 | 😎 ☀️ 🌞 🕶️ 😳 👵 🧑‍🚀 👨‍🚀 |
| 飛機 | zoru | 😘 🧑‍✈️ 👨‍✈️ 👩‍✈️ 🕊️ 🪶 🪽 🪿 | 🧑‍✈️ ✈️ 🛫 🛬 😘 👨‍✈️ 👩‍✈️ 🕊️ |
| 飛機, 😘 was used | zoru | the same as above | the same as above |

The full lists are from an Android 15 emulator. On an iPhone simulator with iOS 18.1 all emoji that were in view were the same, in the same order.

LIME 6.1.38 does not have ❤️ ☀️ ✈️ at all (#335). There the list for 飛機 has no 🕊️, and 🎢 is the last one. For 愛心 and 太陽 it is the same as "Before".

## Affected platforms

Android and iOS. Both build the same query and sort in the same way.

## Root cause

`buildEmojiCandidateQuery` in `LimeDB.java` and `LimeDB.swift`, since commit `be638ecf` (2026-05-10). For 飛機 it made one query, `飛機* OR 飛*`. The results were sorted by the last use and then by the order of Unicode, and cut after eight. Nothing in the sort order said which emoji matched the whole word.

## Fix

- LIME now makes two queries: first `飛機*`, then `飛*` for the places that are left. The second one does not run if the first one gives eight emoji. No emoji appears two times.
- **The emoji of the whole word always come first.** A used emoji moves to the front of its own group only. So ✈️ is there for 飛機 even if 😘 was used yesterday.
- Inside each group the order is as before: the last used first, then the order of Unicode. ❤️, ☀️ and ✈️ are therefore in second place and not in the first.
- If the whole word finds nothing, the result is the same as before.
- English does not change. LIME never searched for the first letter of an English word.
- The search in the emoji panel does not change. It never used the first character.

Commit `9580b114`.

### Speed

The time for one key, the search and the emoji together, with empty caches and nearly 280 different inputs. The values are the median in milliseconds, two runs each.

| Device | Before | After |
|---|---|---|
| Android emulator | 1.28 and 1.23 | 1.23 and 1.26 |
| iPhone simulator | 1.74 and 1.78 | 1.76 and 1.76 |

One query with one more sort key gives the same results, but took about half as long again for a word of two or more characters. On iOS both queries use one read of the database and one prepared statement. Without this, a key took about 0.1 ms longer.

## Why no regression test found it

- `testEmojiDbV2SchemaSearchAndUserRecordPreservation` on Android and `testEmojiCandidateSearchBroadensMultiCharacterChineseToFirstCharacter` on iOS use a table with one or two emoji of their own. With so few rows nothing is pushed out, and the order cannot be wrong.
- One test on each platform expected the text `國旗* OR 國*`. So they protected the query that has the fault.
- `test_3_6_4_4_injectEmoji_inserts_at_correct_position` on iOS only checks that the list did not become shorter.
- No test looked at the emoji of a Chinese word of two characters in the real file. For #335 the bar was checked only with the English word airplane, which has no first character.
- The document `EMOJI_DB_V2.md` said that the query keeps the relevance of the whole word. The sort order did not do that, and no test checked the sentence.

## Regression tests now

All tests of the table pass on the new code. "Yes" means that the same test failed on the code without the repair.

| Test | Platform | Failed on the old code? | Runs on GitHub for each pull request? |
|---|---|---|---|
| `LimeDB105IntegrationTest/emojiOfTheWholeWordComeFirst`, `LimeDBTest/testEmojiOfTheWholeWordComeFirst`: the full lists for 愛心, 太陽 and 飛機 with the real file, 愛的人 (the whole word finds nothing) and airplane | Android, iOS | yes, on both | after the merge, in the gate |
| `LimeDB105IntegrationTest/usedEmojiStaysInItsGroup`, `LimeDBTest/testUsedEmojiStaysInItsGroup`: used emoji of both groups | Android, iOS | yes, on both | the same |

Two older tests expected the text of the old query. They now expect the two queries. No older test expected the old order of the emoji.

## Verification done and still open

- [x] Both apps build.
- [x] Android, new code: `LimeDB105IntegrationTest` (23), `LimeDBTest` (221), `SearchServerTest` (265), `LIMEServiceTest` (296), `LDQPDictionaryTest` (13), `LDQPRegressionTest` (17) and `DefaultChoiceTest` (10) pass. On the old code exactly the two new tests of `LimeDB105IntegrationTest` fail.
- [x] iOS, new code: all of `LimeTests` pass (5 skipped). On the old code the two new tests fail.
- [x] The candidate bar compared before and after on both platforms, with the same steps.
- [x] 2,650 words calculated with both kinds of search index, FTS4 of Android and FTS5 of iOS: the same results, and no emoji two times.
- [x] Build and complete tests after the merge with the branches of #322, #323 and #341, at commit `48879497`, which also has the repair of #347. Android: 1,392 tests on the emulator and 63 on the computer, no failure. iOS: 1,358 of `LimeTests` pass, 5 are skipped, no failure.
- [x] `LDQPHostTest` on Android, which types in a real text field: all 30 pass. They are a part of the 1,392.
- [x] `LDQPHostUITest` on iOS, the same on the iPhone, in the state of #349 before the repair of #357: all 27 required tests pass on the iOS 18.1 simulator.
- [ ] Merge and release.

## Known limits

- If a word has eight or more emoji of its own, an emoji of the first character is not shown, even if it was used. This is so for 47 of the 2,250 words with two or three characters in the emoji file.
- 日本 has nine emoji of its own, and 🇯🇵 is the ninth. The candidate bar does not show it before it was used. The panel does.
- 國旗 finds no flag, because the data does not have this word. 臺灣 and 韓國 found nothing for the same reason; #347 repairs that.
