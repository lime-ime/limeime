# Issue #347: 臺灣, 韓國, 香港 and 澳門 find no emoji

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/347
- State: **confirmed defect; repaired with pull request #348, which is also in pull request #349, and tested on both platforms; not merged and not in a release yet**
- Repair: commits `3d29ca95` (search and build script) and `48879497` (names and tests), on top of pull request #343
- Classification: missing search words in the data
- Affected release: LIME 6.1.38
- Platforms: Android and iOS
- Seen with: pull request #343, commit `9580b114`. The words are missing in the emoji file of 6.1.38 too.
- Related: #29 (Emoji的缺失和更新, closed) brought this data. #335 is about missing emoji, not missing words. #342 is about the order in the candidate bar; this repair needs it. Design: `docs/EMOJI_DB_V2.md`
- Last reconciled: 2026-12-24

## Reproduction

Android 15 emulator and iPhone simulator with iOS 18.1, 注音, the table phoneticcomplete, nothing used yet.

| Word | Keys | Search in the panel | Candidate bar, with the word as the first candidate |
|---|---|---|---|
| 台灣 | w9j0 | 🧋 🇹🇼 | 🧋 🇹🇼 🕎 |
| 臺灣 | w9j0 | nothing | nothing |
| 南韓 | s0c0 | 🇰🇷 | 🇰🇷 🐧 🪷 🫓 🥧 🎃 ↘️ ⬇️ |
| 韓國 | c0eji | nothing | nothing |

台灣 is the first candidate of `w9j0`. 臺灣 becomes the first one when the user has picked it before; the test sets its score for this.

The panel gives the same on both platforms. The lists of the bar are from Android. On the iPhone the emoji in view were the same: 🧋 for 台灣, 🇰🇷 🐧 for 南韓, none for the other two.

## Size of the fault

Calculated with the real emoji file and the queries of LIME.

**臺 and 台.** The 注音 table has 25 words with 臺.

- Panel: only 臺灣 and 臺 have another result than with 台. The other words, such as 臺北, find nothing in either form.
- Candidate bar: 18 of the 21 words with one to three characters differ, for example 臺, 臺灣, 臺灣人, 臺北, 臺中, 臺南 and 臺幣. With 台 they show 🧋 🕎 🇹🇼, because LIME also searches for the first character. With 臺 they show nothing.

**Names of countries and regions.** The list has 19 usual names that found no flag. It is the same list as in lime-core (`txt/emoji_country_names.txt`, commit `e628d71`), so LIME 6 and LIME 7 find the same flags.

| Kind | Names |
|---|---|
| In the 注音 table, so the user can meet them in the bar and in the panel | 臺灣, 中華民國, 韓國, 香港, 澳門, 俄國, 澳大利亞, 祕魯 |
| Not in the table, only possible in the panel | 大韓民國, 印度尼西亞, 阿聯, 阿聯酋, 教廷, 歐洲聯盟, 波赫, 塞普勒斯, 巴紐, 衣索匹亞, 賽席爾 |

香港 and 澳門 are the clearest cases besides 臺灣 and 韓國: the data has only 中國香港特別行政區 and 中國澳門特別行政區, and LIME compares the start of a word. 朝鮮 and 馬其頓 are not in the list, because they also mean something else.

**日本 is different.** It finds 🇯🇵 in the panel, at place 9. The candidate bar shows eight, so the flag is not there. More search words do not change this.

**國旗** finds nothing in the panel. The data has only 旗子. This repair does not change it.

**Other pairs of forms.** Of about 50 pairs, these give a word of the 注音 table that finds nothing, while the other form finds something: 祕/秘 (祕魯, 神祕, 祕密), 裏/裡 (這裏), 菸/煙 (香煙, the data has 香菸) and 週/周 (周年). 羣/群 has no such word.

## Root cause

`scripts/build_emoji_db.py` takes the names and tags of emojibase-data without other forms. For a flag there is one name, for example 旗子：台灣, and the tags are only the code of the country and 旗子. The search compares the start of whole words and does not treat 臺 and 台 as equal.

## Repair

- `scripts/emoji_names.txt` has more names, one name and its emoji in each line. `scripts/build_emoji_db.py --names` writes them at the end of `tags_tw`, each with the mark U+E000 before it and without its single characters.
- A name counts only as the complete word. The search uses the start of a word and, in the candidate bar, its first character. As a usual keyword, 中華民國 would bring 🇹🇼 to words with 中, and 大韓民國 would bring 🇰🇷 to words with 大. So the search also looks for the mark and the typed word, without the star.
- Nobody can type the mark, because the search drops it. An older LIME does not find the names, and its other results are the same.
- 臺 becomes 台 and 祕 becomes 秘 in the typed text, only for the emoji search. The data has no 臺 and no 祕.
- The version text `17.0-2` stays, because no release has had it. A test build that already has a file with this text does not load the new one; install it fresh.

Calculated with the real file, FTS4 (Android) and FTS5 (iOS), all 51,899 words of the 注音 table, with no used emoji, with 60 used ones and with the flags of the list used: only the names and words with 臺 or 祕 give other emoji than before.

The search of lime-core at `e628d71` gives the same emoji in the same order for the 19 names and for 臺北, 臺中, 臺幣 and 神祕, in the bar and in the panel. For all words of the table, only ten words in the bar (nine names of countries that emojibase already has, such as 日本 and 美國, and 國旗) and 國旗 in the panel differ. lime-core has its own rules for these, and they are not a part of this repair.

In the panel, 韓 finds nothing, as before, and 韓國 finds 🇰🇷. A name together with a second word (國旗 韓國) finds nothing in the panel, as before.

## Why no regression test found it

- No test searched for a word in two forms, and none for a usual name of a country that is not the name in the data.
- The tests of the real file ask if there are results at all, and since #335 for the number of emoji and for 愛心, 太陽 and 飛機. These words have one form.
- The tests with 國旗 and 日本 put their own rows into the table, so they pass although the real file gives nothing for 國旗.

## Regression tests

All are in the gate list.

| Android `LimeDB105IntegrationTest` | iOS `LimeDBTest` | Protects |
|---|---|---|
| `namesFindTheirFlag` | `testNamesFindTheirFlag` | each name of the list, in the panel and in the bar |
| `namesCountOnlyAsTheCompleteWord` | `testNamesCountOnlyAsTheCompleteWord` | 韓, 大, 中, 香蕉 and others do not get these flags, also after a flag was used |
| `bothFormsOfACharacterFindTheSameEmoji` | `testBothFormsOfACharacterFindTheSameEmoji` | 臺灣 = 台灣, 臺北 = 台北, 神祕 = 神秘 and others |

`scripts/test_build_emoji_db.py` checks the list, the mark in both apps, and that the file has the names of the list.

## Results

Android 15 emulator and iPhone simulator with iOS 18.1, LIME installed fresh for each run, commit `48879497`. This commit also has the merged state of #322, #323, #341 and #343.

| Run | Android | iOS |
|---|---|---|
| Old code (`2ac192f1`) with the new tests | the two tests of the names and of both forms fail, and the test of the query text | the same two fail, and the two tests of the query text |
| Names as usual keywords | `namesCountOnlyAsTheCompleteWord` fails | not run on the device; the calculation gives the same failures with FTS5 |
| New code, complete unit tests | 1,392 tests on the emulator (30 of them host tests) and 63 on the computer, no failure | 1,358 passed, 5 skipped, no failure |
| Update from 6.1.38 with two used emoji | 1,707 emoji become 1,914, 16 flags have names, 😀 and 🇰🇷 keep their counts, the second start changes nothing | the same |

Before and after, nothing used yet:

| Word | Panel before | Panel after | Bar before | Bar after |
|---|---|---|---|---|
| 臺灣 | nothing | 🧋 🇹🇼 | nothing | 🧋 🇹🇼 🕎 |
| 韓國 | nothing | 🇰🇷 | nothing | 🇰🇷 |
| 香港 | nothing | 🇭🇰 | 🐒 🪻 🌿 🍄 🍈 🍌 🫚 🍄‍🟫 | 🇭🇰 🐒 🪻 🌿 🍄 🍈 🍌 🫚 |
| 臺北 | nothing | nothing | nothing | 🧋 🕎 🇹🇼 |

臺北 finds nothing in the panel, the same as 台北, because no emoji has this word. The lists of the bar are from Android.

## Done later and still open

- [x] `LDQPHostUITest` on iOS, which types in a real text field, in the state of #349 before the repair of #357: all 27 required tests pass on the iOS 18.1 simulator.
- [ ] Merge and release.
