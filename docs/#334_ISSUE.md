# Issue #334: Android: 簡 to 繁 turns common characters into wrong ones, for example 台 into 颱

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/334
- State: **confirmed defect; repaired with pull request #322 and the later corrections in commit `ccb9caa8`. Both are in pull request #349, not merged and not in a release yet**
- Classification: wrong data, found while the tables for the next major version were compared
- Affected release: LIME 6.1.38; the table is from 2010
- Platforms: Android for the conversion; both platforms for the scores of an import (see Fix)
- Related: #185 asks for a key that switches the conversion. That is another subject
- Last reconciled: 2026-12-24

## Problem statement

LIME on Android converts the output with `res/raw/hanconvertv2.db`, one character to one character. If a 簡 character has several 繁 forms, the table often had a rare one. The conversion from 簡 to 繁 also changed characters that were already right in a 繁 text: 台, 只, 出 and 面 are correct 繁 characters too.

## Reproduction and evidence

The same keys, typed with the 注音 keyboard on an Android 15 emulator:

| Conversion | Meant text | LIME 6.1.38 | With the repair |
|---|---|---|---|
| 簡 to 繁 | 台上只有他出面 | 颱上隻有他齣麵 | 台上只有他出面 |
| 簡 to 繁 | 发现一个问题 | 髮現一箇問題 | 發現一個問題 |
| 繁 to 簡 | 檔案重疊 | 檔案重迭 | 档案重叠 |

Compared with the new table: from 簡 to 繁, 256 of 2,582 characters change and 339 are new. From 繁 to 簡, 71 of 6,729 change and 840 are new.

## Affected platforms

- Android: yes.
- iOS: not the conversion, because the iPhone uses the one of iOS. The iPhone reads only the scores from the same file.

## Root cause

The rows of the table, which came into LIME in 2010. Its source was not recorded. The code of the conversion was right.

A second fault was found in the same place. LIME copied the file of the app over the old one, but left the files `-wal` and `-journal` of a stopped process beside it. With another table, SQLite then reports a damaged file, and a converted word is empty until the next start. No released version had another table since 2011, so no user met this fault. This repair would have made it visible, mainly on Android 9.

## Fix

- The table is built from OpenCC 1.4.2 (Apache License 2.0) with 87 corrections for single characters. 46 of them came on 24 December 2026, after the pull request: common words such as 岳父, 吉凶 and 復甦 were still wrong. `scripts/build_hanconvert_db.py` builds it from one text file, which is also the license notice in the apps.
- The same file has the scores that LIME gives to characters of an imported text table without scores. They are now calculated from a language model with a known license. Installed tables and learned words do not change.
- `LimeDB.checkHanDB` deletes the old file with its `-wal` and `-journal` before the copy, once in each process.
- After an error, `LimeHanConverter` gives the original text and never a part of it.

The setting and its three choices stay as they were.

## Why no regression test found it

- No test on Android compared the result of the conversion with the right characters.
- The table came as a finished file. There was no script that could build it again and no record of its source.
- For 6.1.38, GitHub ran no app test for pull requests.

## Regression tests now

`HanTableTest` (Android) has twelve tests, all in the list of required tests of the gate:

- `simplifiedBecomesTheUsualTraditional`, `traditionalBecomesSimplified`, `traditionalTextStays`, `otherTextStays`
- `commonWordsBecomeTraditional`, `commonWordsBecomeSimplified`: the words of the later corrections
- `importWithoutScoresTakesTheScoresOfTheTable`; `LimeDBTest` has the same numbers on iOS
- `updateReplacesTheOldTable`, `updateReplacesTheOldTableAndItsWal`, `updateReplacesTheOldTableAndItsJournal`
- `openConnectionStillReadsAfterTheCopy`, `errorKeepsTheText`

`scripts/test_build_hanconvert_db.py` builds the file again and compares it. It runs in the workflow `database-integrity.yml`.

## Verification done and still open

- [x] Android 15 emulator: 65 of 65 tests that were run for this change passed.
- [x] iOS 18.1 simulator: 359 of 359 passed.
- [x] Update from a debug build of 6.1.38 on the emulator: the new table was in place, and the setting and the learned scores stayed.
- [x] The sentences above, typed in the real app before and after.
- [x] The same tests with the 46 later corrections, on the Android 15 emulator and the iOS 18.1 simulator. The first two checks above ran with the table before them.
- [x] With the table before the corrections, `commonWordsBecomeTraditional`, `commonWordsBecomeSimplified` and `importWithoutScoresTakesTheScoresOfTheTable` fail on Android and `testImportWithoutScoresGivesTheScoresOfAndroid` fails on iOS.
- [ ] A real phone, and Android 9 itself. Tests make the files that it leaves behind.
- [ ] Merge and release.

## Known limits

- The conversion knows no words, only characters. 头发 becomes 頭發; the old table gave 頭髮, but it also made 髮現 from 发现.
- A conversion of whole words is planned for a later major version.
