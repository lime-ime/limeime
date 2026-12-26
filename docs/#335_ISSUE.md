# Issue #335: 207 emoji are missing, for example ❤️ ☀️ ✈️ ☎️ ✏️

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/335
- State: **confirmed defect; repaired with pull request #323, which is also in pull request #349, not merged and not in a release yet**
- Classification: missing data, found by comparing the file with Unicode
- Affected release: LIME 6.1.38; the fault is there since 6.1.12
- Platforms: Android and iOS, which use the same file
- Related: #29 (Emoji的缺失和更新, closed). Its answer was the new emoji file, and that file has this fault. Design: `docs/EMOJI_DB_V2.md`
- Last reconciled: 2026-12-24

## Problem statement

`LimeStudio/app/src/main/res/raw/emoji.db` has 1,707 emoji. Unicode 17.0 has 1,914 without skin tones. All 207 missing ones contain U+FE0F, the invisible character that asks for the coloured picture.

| Group | Missing |
|---|---|
| Symbols | 69 |
| Travel & Places | 49 |
| Objects | 49 |
| People & Body | 12 |
| Activities | 11 |
| Smileys & Emotion | 8 |
| Animals & Nature | 6 |
| Food & Drink | 2 |
| Flags | 1 |

158 other emoji with U+FE0F were there, for example 🧑‍✈️ and 1️⃣.

## Reproduction and evidence

The searches of the emoji panel, calculated from the two files with the query of LIME:

| Search | Released file | Repaired file adds |
|---|---|---|
| 愛心 | 6 results | ❤️ |
| 太陽 | 😎 🌞 | ☀️ 🕶️ |
| 飛機 | 🧑‍✈️ 🛫 🛬 | ✈️ |
| heart | 43 results | ❤️ ❣️ ♥️ |
| sun | 10 results | ☀️ 🌤️ 🌥️ 🌦️ ⛱️ 🕶️ |

Seen on an Android 15 emulator and an iPhone simulator with iOS 18.1.

- Panel: on Android ❤️ ☀️ ✈️ ☎️ ✏️ are not in the groups with the old file, and each is there once with the new one. On the iPhone the page with ❤️ was compared.
- Search 飛機: before 🧑‍✈️ 🛫 🛬, after 🧑‍✈️ ✈️ 🛫 🛬.
- Search heart: ❤️ ❣️ ♥️ are added.

## Affected platforms

Android and iOS. The iPhone app and its keyboard copy the Android file when they are built.

## Root cause

`build_rows` in `scripts/build_emoji_db.py`, since commit `185cc91f` (2026-05-09). It takes the emoji from `emoji-test.txt` and looks for the same code in emojibase-data. For ❤️ the first has `2764 FE0F` and the second `2764`. When the exact code was not found, the script skipped the emoji without a message.

## Fix

- The script looks for the code without U+FE0F if the exact one is missing. If an emoji without skin tone still has no record, it stops with an error.
- The file was built again from the same versions: `emoji-test.txt` 17.0 and emojibase-data 17.0.0. As a check of the sources, the old script gives exactly the released 1,707 rows with them.
- The file has 1,914 rows. The 1,707 old rows are the same: names, search words, groups, order and version of each emoji.
- **The version text of the file is now `17.0-2`.** LIME copies the file into `lime.db` only if this text is not the one it already has. With the old text `17.0`, an installed LIME would never have received the new emoji.
- The full texts of the Unicode License V3 and the MIT license of emojibase are now in the Android app, the iPhone app and the iPhone keyboard.

Commit `d5c38a99`.

### Update, used emoji and backups

| Case | Result |
|---|---|
| Update of LIME | The new file is copied when the database is opened. The used emoji and their counts stay |
| Restore of a backup from an older LIME | The backup has the old text, so the new file is copied after the restore. The counts of the backup stay |
| Back to 6.1.38, or a backup of the new LIME restored there | The old LIME copies its old file and deletes the counts of the 207 emoji. The others stay |
| Update again after that | The 207 emoji are back, but their counts are not |

The app tests check the first two rows on both platforms. All four rows except the restore were also done with the real apps on Android, from the 6.1.38 debug build to the new build and back:

| Step | Emoji in the database | Version | Count of 😀 | Count of ❤️ |
|---|---|---|---|---|
| 6.1.38, both used | 1,707 | 17.0 | 2 | 1, but not shown among the recent ones |
| Update | 1,914 | 17.0-2 | 2 | 1, now shown first |
| Back to 6.1.38 | 1,707 | 17.0 | 2 | deleted |
| Update again | 1,914 | 17.0-2 | 2 | not there |

The deletion in the third case is not changed. It takes away only the place of these emoji among the recent ones, which comes back when they are used again. No text and no table is lost. Released versions would do it in any case.

On Android, ❤️ could be used before from the list that the panel shows when no emoji was used yet. LIME saved this, but could not show it among the recent emoji. After the update it appears there. On iOS the database refused to save it.

## Why no regression test found it

- `scripts/test_build_emoji_db.py` tests the builder only with emoji whose codes are equal in both sources, such as 😀 and 🇯🇵.
- No test compared the number of emoji with Unicode, and no workflow ran the test of the builder.
- `LimeDBTest` on both platforms puts its own rows into the table (`testEmojiDbV2SchemaSearchAndUserRecordPreservation` on Android). On iOS, `testEmojiCategoryPagesLoadFromDatabaseGroupsInCatalogOrder` even has ❤️ in these rows, so it passes although the real file does not have it.
- `LimeDB105IntegrationTest` on Android and the `testDB103...` tests on iOS read the real file, but only ask if there is more than nothing.
- `testLimeDBEmojiConvertReturnsResults` on iOS accepts an empty result.
- For 6.1.38, GitHub ran no app test of Android or iOS for pull requests.

## Regression tests now

All tests of the table pass on the new code. "Yes" means that the same test failed on the code without the repair.

| Test | Platform | Failed on the old code? | Runs on GitHub for each pull request? |
|---|---|---|---|
| `scripts/test_build_emoji_db.py`: U+FE0F in the builder, 1,914 rows, old rows unchanged, version of the file and of both apps equal | file and script | yes, with the old script and file: 1,707 instead of 1,914 rows, and ❤️ left out | after the merge, if the pull request changes the file or a script for data files |
| `LimeDB105IntegrationTest/emojiFileHasEveryEmoji`, `LimeDBTest/testEmojiFileHasEveryEmoji` | Android, iOS | yes, on both | after the merge, in the gate |
| `.../searchAndPanelShowEmojiWithVariationSelector`, `.../testSearchAndPanelShowEmojiWithVariationSelector`: 愛心, 太陽, 飛機, heart, sun, and no emoji twice | Android, iOS | yes, on both | the same |
| `.../updateBringsTheNewEmojiAndKeepsTheCounts`, `.../testUpdateBringsTheNewEmojiAndKeepsTheCounts` | Android, iOS | yes, on both | the same |
| `.../restoreOfAnOlderBackupBringsTheNewEmojiAndKeepsTheCounts`, `.../testRestoreOfAnOlderBackupBringsTheNewEmojiAndKeepsTheCounts` | Android, iOS | yes, on both | the same |
| `.../licensesOfTheEmojiAreInTheApp`, `.../testLicensesOfTheEmojiAreInTheApp` | Android, iOS | yes, on both | the same |

## Verification done and still open

- [x] Sources, number of rows and the old rows compared.
- [x] No two rows differ only in U+FE0F.
- [x] Read on both platforms: refresh, restore, search, panel, candidates, recent emoji and deletion of a character. Emoji are compared as whole texts, and no place was found that cuts them.
- [x] The tests of the file and its builder, of the test list and of weak tests pass.
- [x] Both apps build.
- [x] Android, new code: `LimeDB105IntegrationTest` (21), `LimeDBTest` (221), `SearchServerTest` (265), `DBServerTest` (80), `LIMEServiceTest` (296), `KeyboardLayoutResourceTest` (11) and `IntegrationTestBackupRestore` (17) pass. On the old code exactly the five new tests fail.
- [x] iOS, new code: all of `LimeTests` pass (1,277 passed, 5 skipped). On the old code the five new tests fail.
- [x] Update from 6.1.38 on Android, and pictures before and after on both platforms.
- [ ] Update from 6.1.38 with the real app on iOS. Only the app test covers it.
- [ ] An old Android phone.
- [ ] Merge and release.

One older test on each platform (`testEmojiDbV2SchemaSearchAndUserRecordPreservation`, and the emoji tests of `LimeDBTest` on iOS) put its own rows under the version text `17.0`. LIME now replaces such rows with the real file, so on Android the test failed at first. These tests now use the version constant of the app.

## Known limits

- The candidate bar still does not show ❤️, ☀️ and ✈️ until they were used once. See below and #342.
- Whether a phone can draw an emoji depends on its font. 200 of the 207 are from Emoji 0.6 to 1.0. Three are from 11.0 and 13.0, so Android 7.1, the oldest supported version, probably shows a box for them.
- The built-in list that is used when the database gives nothing has 23 emoji without U+FE0F, such as ✈ and ☀. If one is used from there, it does not appear among the recent emoji.
- Some tables have plain signs such as ♀, ↖ or ™ as words. Such a sign can stand next to its emoji. These are two different characters.

## Not part of this repair: the candidate bar

The bar with the new file, 注音 table. The full lists are from Android. On the iPhone all emoji that were in view are the same in the same order; ☀️ after one use was outside the picture there:

| Word | Emoji before the first use | After ❤️, ☀️ or ✈️ was used once |
|---|---|---|
| 愛心 | 🥰 😍 😘 😗 😳 💌 💘 💝 | ❤️ 🥰 😍 😘 😗 😳 💌 💘 |
| 太陽 | 😎 😳 👵 🧑‍🚀 👨‍🚀 👩‍🚀 🫃 🫄 | ☀️ 😎 😳 👵 🧑‍🚀 👨‍🚀 👩‍🚀 🫃 |
| 飛機 | 😘 🧑‍✈️ 👨‍✈️ 👩‍✈️ 🕊️ 🪶 🪽 🪿 | ✈️ 😘 🧑‍✈️ 👨‍✈️ 👩‍✈️ 🕊️ 🪶 🪽 |

LIME searches for the whole word and for its first character together, sorts by the order of Unicode and takes the first eight. So 😘 is offered for 飛機 because 飛 is in 飛吻. The released version works in the same way, and for 愛心 and 太陽 the bar is the same as before.

It is decided that the emoji of the whole word will come before those of the first character. That is #342.
