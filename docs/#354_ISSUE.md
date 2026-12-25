# Issue #354: a new installation of 注音 shows the keys of 標準 although 許氏 or 倚天 is chosen

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/354
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `1b41e53b`
- Classification: wrong layout after an import
- Affected release: LIME 6.1.38
- Platforms: Android: all types of 許氏 and 倚天. iOS: 許氏 (英文) and 倚天 26 鍵 (英文); the other types always show their own layout
- Related: #351 and #355 are other ways to a keyboard that shows one type and reads another
- Last reconciled: 2026-12-25

## Problem statement

After a download or an import of a 注音 table, the keyboard showed the keys of 標準, and LIME still read them as 許氏 or 倚天. So the characters did not fit the keys. The same happened if 注音 was removed and installed again, with and without the learned words.

## Reproduction and evidence

LIME 6.1.38 itself was run on 25 December 2026, and the merged code with the same steps. On Android it was the released APK on an Android 15 emulator. On the iPhone it was the source of 6.1.38, built for a simulator with iOS 18.1. The table was the 注音 table that LIME offers, imported from a file.

Android, a file with 注音 is opened with LIME while another type is chosen:

| Type | Layout before | After, LIME 6.1.38 | After, merged code |
|---|---|---|---|
| 許氏 (英文) | `limenum` | `phonetic` | `limenum` |
| 許氏 (符號) | `hsu` | `phonetic` | `hsu` |
| 倚天 41 鍵 | `phoneticet41` | `phonetic` | `phoneticet41` |
| 倚天 26 鍵 (英文) | `limenum` | `phonetic` | `limenum` |
| 倚天 26 鍵 (符號) | `et26` | `phonetic` | `et26` |

`phonetic` is the layout of 標準. The type stayed in all cases.

iPhone, 許氏 (英文) is chosen, 注音 is removed and imported again: the layout is `phonetic` with 6.1.38 and `limenum` with the merged code.

What the user gets with 許氏 (英文) after closing and opening the keyboard: 6.1.38 shows the keys of 標準. The keys that show ㄋㄧˇㄏㄠˇ give 死於3生3 on Android and 四3生3 on the iPhone. With the merged code the keyboard shows the letters, and `nefhwf` gives 你好 on both.

The tests:

On the iPhone, the test on the old code gives the layout `phonetic` (標準) for every type of 許氏 and 倚天: after the import of a table that names this layout, after a new installation, and after the import of a text.

On Android, the test on the old code stopped at its first case, a table that names no layout: there was no layout at all. It did not come to 許氏 or 倚天. The runs above show these cases for Android. With the repair all cases pass on both platforms.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. A few entry points that the tests need were added to it with the old behaviour, so that the tests compile.

## Root cause

- Every table of 注音 that LIME offers names the layout of 標準. The import copied it and did not look at the type that the user has chosen.
- When 注音 is removed, its layout goes, but the type stays in the settings.
- The import of a text on iOS always set the layout of 標準. Android already used the right one there (read).

## Repair

Both platforms use the same rule, in the same transaction as the import:

- If the table names the layout of 標準 or none, the layout is the one of the chosen type. A new user gets 標準.
- If the table names another layout, it is there on purpose and stays. If it shows the symbols of 倚天 or 許氏, the type follows it.

## Why no regression test found it

The tests of an import compared the words, the scores and the name of the table. No test imported a 注音 table while 許氏 or 倚天 was chosen, and no test compared the layout with the type.

## Regression tests

All are in `DataSafetyTest` and also by name in the list of required tests.

| Test | Platform | On the old code |
|---|---|---|
| `phonetic_importedTableGetsTheLayoutOfTheChosenType` | Android | red at the first case, see above |
| `phonetic_layoutThatATableNamesOnPurposeStays` | Android | red: with 標準 and a table for 許氏, the type stayed 標準 |
| `testImportedPhoneticTableGetsTheLayoutOfTheChosenType` | iOS | red for every type of 許氏 and 倚天, with `phonetic` instead of the right layout |
| `testLayoutThatAPhoneticTableNamesOnPurposeStays` | iOS | red: the same as on Android, for four of the pairs |

## Results

- LIME 6.1.38 in the app: the keys of 標準 with every type of 許氏 and 倚天 on Android, and with 許氏 (英文) on the iPhone. The merged code: the right layout (pictures).
- All four tests are red on the old code and green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] Import 注音 again in the app, before and after the repair.
- [ ] The same with the download button. It was only tested with a file.
- [x] Merge.
- [ ] Release.

## Known limits

- A phone that has the wrong pair already keeps it after the update, because LIME cannot know if the user picked the layout of 標準. Picking another type and then the right one again repairs it, and so does a new installation of 注音.
- If the user had picked another layout, for example LIME 預設鍵盤 with 許氏, an import sets the layout of the type again.
