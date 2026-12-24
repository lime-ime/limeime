# Issue #336: The import of a table without scores changes the order of the candidates

Issue: https://github.com/lime-ime/limeime/issues/336

## Current status

Repaired and tested on both platforms; the pull request follows after #322. Not in a release yet.

## Problem statement

A .cin file normally has a code and a word in each line, and no score. The order of the words is the wish of the author. After the import, LIME shows the words of one code in another order. The setting 啟動選取排序 must be on, and it is on by default.

Issue #91 has the same wish: words with the same code in the order of the file. The person had the setting off, and the repair of #91 made the order right only for this case. The case with the setting on was never decided. It is decided now: the order of the file stays.

## Reproduction and evidence

Import 哈哈倉頡 20260723 and type `k`. The file has 在, 大, 乂. LIME shows 大 first.

Calculated with a model of the sorting, for codes with two or more words:

| Table | Such codes | Another first word |
|---|---:|---:|
| 哈哈倉頡 20260723 | 4,533 | 113 |
| 三碼 20260816 | 5,514 | 694 |
| OpenVanilla array30 | 17,178 | 2,899 |
| OpenVanilla dayi3 | 1,439 | 604 |

## Affected platforms

Android and iOS, LIME 6.1.38. Only text tables without base scores that a person imports. The tables that LIME offers for download have their own scores. Android has filled in the scores since before the present project history (6494cd03). The iPhone does it since the repair of #176.

## Root cause

A row without a base score got the score of its word from the 繁簡 table (`importTxtTable` in `LimeDB.java`, `importTxtFile` in `LimeDB.swift`). The search sorts by the scores before it looks at the row number (`getMappingByCode` on both platforms). So the row number decided only between equal scores.

A score of 0 for each row is no repair: #176 showed that smart input then builds no phrase.

## Fix

A new small class, `ImportScores`, on both platforms (542b51bd). For rows without a base score:

1. The first row of a code gets the score of its word, but at least 2, so smart input can use the code.
2. A later row never gets more than a row before it with the same code.
3. A single character after a longer word gets 0, because LIME shows single characters with a score before longer words.

A score in the file never changes, also when it is 0. The sorting, the learned scores and the format of the export stay as they were. `docs/CIN_LIME_SPEC.md` 2.5.1 has the rule.

## Why no regression test found it

- **The order was tested only with the setting off.** `cinImportPreservesDuplicateCodeOrderWhenSelectionSortDisabled` (Android) and `testCinImportPreservesDuplicateCodeOrderWhenSelectionSortDisabled` (iOS) come from #91. No test imported a table without scores and looked at the order with the setting on, which is what most people have.
- **The test of the filled scores had one word for each code.** `testScorelessCinImportSeedsBaseScoresForCustomTable` (iOS, from #176) checks the scores of 我, 也 and 是, each with its own code. So it could not see that the scores move the words.
- **The tests with a complete table count only the rows.** `testIssue242ExactTricodeCinImportsAndPublishesEveryRow` (iOS) imports all of 三碼 and does not look at the order.
- At 6.1.38 no test of the app ran on GitHub for a pull request.

## Regression tests now

Both platforms use the same three files, `import_order.cin`, `import_order.lime` and `import_order_expected.txt`, and the complete table 三碼.

| Android | iOS (LimeDBTest) | What it checks |
|---|---|---|
| ImportScoresTest, four tests | testImportScoresOfEachRule | each rule with fixed numbers |
| ImportOrderTest/importWithoutScoresKeepsTheOrderOfTheFile | testImportWithoutScoresKeepsTheOrderOfTheFile | rare first word, longer word before a character, rows that stand apart, the same row two times, characters outside the BMP, files with some scores |
| ImportOrderTest/exportAndImportKeepTheOrderOfTheFile | testExportAndImportKeepTheOrderOfTheFile | the order and all scores after an export and a new import |
| ImportOrderTest/scoresInTheFileStay | testImportKeepsTheScoresInTheFile | scores in the file, also 0 |
| ImportOrderTest/everyCodeOfARealTableKeepsItsOrder | testEveryCodeOfARealTableKeepsItsOrder | all 5,514 codes of 三碼 with two or more words |

All are in `scripts/ldqp_required_tests.txt`, so the gate requires them.

## Verification done and still open

Done: the four ImportScoresTest passed on the computer. The numbers of testImportScoresOfEachRule passed as a small program. Five changes of the Java class, one at a time, each broke at least one test. A model of the sorting shows 14 of the 19 codes of the small files in a wrong order without the repair and none with it.

Run on the Android 15 emulator and the iPhone simulator on 2026-12-24:

- With the repair: Android order tests 4 of 4, iPhone LimeDBTest, DBServerTest and SetupImControllerTest 450 of 450. Without the repair all order tests fail on both platforms (1,070 codes of the real table have another order).
- Import of the largest table (117,201 rows): Android about 8.5 s before and 8.75 s after, inside the noise; iPhone 8.8 to 9.0 s before and 9.0 to 9.5 s after.
- 哈哈倉頡, the first words for k, m and o. Before: 大, 一, 人. After: 在, 到, 你, as in the file. Both platforms are the same.

Not run: the import time with one core.

## Known limits

- A table that is already in LIME does not change. The person must import the file again.
- If the author did not sort the file by frequency, a rare word stands first, as in the file. Smart input then builds wrong phrases more often. See the numbers below.
- The setting is needed only for learning now: a word that a person picks still moves up.

### Smart input

Calculated with a model of 6.1.38, for the 2,500 most common words of two characters: how many appear as the built phrase. The first number is Android, the second is iPhone.

| Table | Before | After |
|---|---|---|
| 哈哈倉頡 | 1973 / 1973 | 1977 / 1977 |
| 三碼 | 2127 / 2132 | 2107 / 2115 |
| array30 | 2178 / 2179 | 2179 / 2176 |
| cj5 | 2026 / 2026 | 2010 / 2010 |
| dayi3 | 2250 / 2251 | 2035 / 2026 |

In dayi3 the first word of a code is often rare, and smart input takes the first word. With this rule 台灣 and 一個 no longer appear there.
