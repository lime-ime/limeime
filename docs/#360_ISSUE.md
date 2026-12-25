# Issue #360: 輕鬆: the iPad key ' sends a comma, and W with Shift sends a

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/360
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `a02a04a2`, which also repairs the other layout faults of #359 and #361
- Classification: wrong data in the layout files
- Affected release: LIME 6.1.38
- Platforms: the key `'`: iPad. Shift: Android, iPhone and iPad.
- Related: #231 (roots on the long press of 1 to 6 on the iPhone, closed), see below
- Last reconciled: 2026-12-25

## Problem statement

On the iPad keyboard of 輕鬆, the key `'` sent a comma, so 是 and all other characters with this root had no key. With Shift, the key W sent `a` on all platforms, and the row from Q to P showed the roots of 大易.

## Reproduction and evidence

| Keys | Platform | Sent before | Sent now |
|---|---|---|---|
| `'` (root Ｌ), with and without Shift | iPad, both files | `,` | `'` |
| Shift and W | Android, iPhone, iPad | `a` | `W` |

With Shift, the row from Q to P also showed other roots:

| | Q W E R T Y U I O P |
|---|---|
| Before, on all platforms | 石 山 一 工 糸 火 艸 木 口 耳 (the roots of 大易) |
| Now, the same as without Shift | 手 田 水 口 廿 、 山 戈 人 心 |

By the table, `'` gives 是 and `,` gives the sign ，. `w` gives 田 and `a` gives 日. LIME searches in small letters, so W with Shift must find the same as `w`. These candidates come from the files and the code. The key files are what this report proves. The keyboards of 6.1.38 and of the merged code were also opened on 25 December 2026, on emulators and simulators. Nobody has typed on a real device for it. On Android, Shift and W gave 日 門 鬥 曰 in 6.1.38, the candidates of `a`; it gives 目 田 國 因 now. On the iPhone the keyboard with Shift shows the roots of 大易 in 6.1.38 and the right ones now. On both sizes of the iPad, the key `'` gave a comma in 6.1.38, with the candidates of the comma. It gives 是 now. The iPads are simulators with iOS 18.1, one of 13 inches and one iPad mini; 6.1.38 is built from its source there.

Without Shift the key W was always right. On the iPhone and on Android, `'` is on the long press of 5 and has the right code in the files.

## Size of the fault

Counted in the table of 6.1.38 (`ez.zip` and `ez.limedb`, the same 14,422 rows).

- `'` is in 975 rows with 120 codes. These have 918 characters, and 783 of them have no code without `'`. They could not be typed with this keyboard on an iPad. 是 has a second code, `ao`.
- `w` is in 737 rows, but only a user who presses Shift meets the fault.

## Root cause

- The iPad files had the code 44 on the key with the label `'`. The right code is 39.
- `lime_ez_shift.xml` had the code 97 instead of 87 on W, and the roots of 大易, already in the oldest version in this repository (2011). The iOS files were converted from it and took over both errors.

## Repair

The codes and labels are right in `lime_ez_shift.xml` and in the five iOS files that had an error. No key moved.

## Not the same as #231

#231 is about the long press on the iPhone: the chosen root went into the text and not into the search. Its repair `9a38d34d` is merged but is not in 6.1.38. Commit `a02a04a2` changes nothing in it.

## Why no regression test found it

- The tests of 輕鬆 looked at the six long presses of the iPhone (#231), at the function keys, and that symbol keys show no root with Shift.
- No test compared the label of a key with the character that it sends, and none compared the keyboard with the table.
- The page with Shift was never compared with the normal page.

## Regression tests

| Test | Protects |
|---|---|
| `scripts/test_layout_roots.py` | every root of the table has a key. It finds the fault of `'`. It reads only the normal page, so it does not find the fault of W |
| `KeyboardViewControllerTest/testKeysSendTheCharacterOnTheirLabel` (iOS), `LayoutKeyLabelsTest/keysSendTheCharacterOnTheirLabel` (Android) | a key sends the character on it, in every layout and with Shift |
| `KeyboardViewControllerTest/testEasyInputLayoutsHaveAKeyForEveryRoot` (iOS) | all 46 roots in the three sizes, and the same roots with Shift |
| `LayoutKeyLabelsTest/easyInputShowsTheSameRootsWithShift` (Android) | the same roots with Shift |

The native tests are in the gate list, and `database-integrity.yml` runs the script.

## Results

| Run | Result |
|---|---|
| `scripts/test_layout_roots.py` with the old key files (parent of `a02a04a2`) | fails with 40 missing keys in all: 12 of 倚天 41, 4 of 輕鬆, 24 of 華象 |
| The same script with the repaired files | passes |

The 4 missing keys are `'` in two iPad files, for each of the two archives. A separate comparison of labels and codes in all layout files, with the rule of the native tests, found 8 wrong keys in the old files: `'` in four iPad files, and W in three iOS files and one Android file. It finds none now.

- On the old code `testKeysSendTheCharacterOnTheirLabel`, `testEasyInputLayoutsHaveAKeyForEveryRoot`, `keysSendTheCharacterOnTheirLabel` and `easyInputShowsTheSameRootsWithShift` are red. All are green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [ ] Type the keys on a real iPad, and Shift and W on Android and an iPhone.
- [x] Merge.
- [ ] Release.
