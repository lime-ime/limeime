# Issue #359: iPad: 倚天 41 has no key for ㄘ, and the smaller iPads have none for ㄦ

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/359
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `a02a04a2`, which also repairs the other layout faults of #360 and #361
- Classification: keys missing in the layout files
- Affected release: LIME 6.1.38
- Platforms: iPad. iPhone and Android have both keys.
- Related: #137 (position of ㄘ on 倚天 41, closed) is a request about the order of the keys, not this fault.
- Last reconciled: 2026-12-25

## Problem statement

倚天 41 has 41 symbols, each on its own key. On an iPad the key of ㄘ was missing, and on every iPad below 12.9 inches the key of ㄦ too. So characters with these symbols could not be typed with the right code.

## Reproduction and evidence

On an iPad, choose 倚天 41 鍵 as 鍵盤類型 of 注音 and look for ㄘ at the right of ㄗ, and for ㄦ at the right of ㄥ.

| Layout file | Devices | ㄘ (key `'`) | ㄦ (key `=`) |
|---|---|---|---|
| `lime_et_41_ipad.json` | short side of 870 points or more: 12.9 and 13 inches | missing | present |
| `lime_et_41_ipad_narrow.json` | every smaller iPad | missing | missing |
| `lime_et_41.json`, `lime_et_41.xml` | iPhone, Android | present | present |

No key has the two characters as a long press either. Portrait, landscape and the split keyboard use the same files. The key files are what this report proves. The keyboards of 6.1.38 and of the merged code were also opened on 25 December 2026, on emulators and simulators. Nobody has typed on a real device for it. In 6.1.38 the key ㄘ is missing on both sizes and ㄦ on the small one. With the merged code both keys are there. The iPads are simulators with iOS 18.1, one of 13 inches and one iPad mini; 6.1.38 is built from its source there.

## Size of the fault

Counted in the four 注音 tables of 6.1.38. 倚天 `'` is `h` in the table, and 倚天 `=` is `-`. The last column counts the characters for which every code of the table needs the symbol.

| Table | Symbol | Rows | Characters | Without another reading |
|---|---|---|---|---|
| `phonetic.zip` | ㄘ | 741 of 34,754 | 678 | 472 |
| `phonetic.zip` | ㄦ | 80 | 76 | 57 |
| `phoneticbig5.zip` | ㄘ | 339 of 15,945 | 311 | 229 |
| `phoneticbig5.zip` | ㄦ | 39 | 37 | 32 |
| `phoneticcomplete.zip` | ㄘ | 2,546 of 94,945 | 678 | 472 |
| `phoneticcomplete.zip` | ㄦ | 634 | 76 | 57 |
| `phoneticcompletebig5.zip` | ㄘ | 2,144 of 76,122 | 311 | 229 |
| `phoneticcompletebig5.zip` | ㄦ | 593 | 37 | 32 |

Examples: 次, 從, 菜, 錯 and 二, 兒, 而.

## Root cause

`scripts/build_ipad_layouts.py` makes the iPad files from the iPhone files. The iPhone has ㄘ in its bottom row. `harvest_bottom_row_symbols` moves the characters of this row up, but its call leaves out a list of codes, and `'` (39) is in the list. The key was lost without a message.

`scripts/trim_ipad_layout.py` then makes the files of the smaller iPads. It shortened the digit row until `=` was gone too, although `=` is ㄦ on 倚天 41.

## Repair

- ㄘ is at the right of ㄗ in every iPad file, and `"` stands there with Shift.
- Large iPad: the key 。， moves to the end of the next row, before the right Shift key, which becomes smaller.
- Smaller iPads: ㄦ is at the right of ㄥ. The keys of the digit row become 7.5 % wide instead of 8 %, and the Enter key becomes smaller.
- Both scripts now keep the two keys, so a new run does not remove them again.

## Why no regression test found it

- The tests of the iPad files looked at the width of the rows, the function keys of the bottom row and a few named keys. None compared a keyboard with the 41 symbols of 注音.
- The scripts check how many keys a row has, not which one is gone.

## Regression tests

| Test | Protects |
|---|---|
| `scripts/test_layout_roots.py` | every root of every released table has a key, on Android, iPhone and both iPad files |
| `KeyboardViewControllerTest/testPhoneticLayoutsHaveAKeyForEverySymbol` (iOS) | each of the 41 symbols stands on its key, for 標準 and 倚天 41 in all three sizes |
| `KeyboardViewControllerTest/testShiftedET41LayoutsKeepTheSymbolKeys` (iOS) | the same keys with Shift |
| `PhoneticLayoutSymbolsTest/phoneticLayoutsHaveAKeyForEverySymbol` (Android) | the same symbols on Android, which had no fault |

The native tests are in the gate list, and `database-integrity.yml` runs the script.

## Results

| Run | Result |
|---|---|
| `scripts/test_layout_roots.py` with the old key files (parent of `a02a04a2`) | fails with 40 missing keys in all: 12 of 倚天 41, 4 of 輕鬆, 24 of 華象 |
| The same script with the repaired files | passes |

The 12 missing keys are ㄘ in two files and ㄦ in one, for each of the four tables.

- On the old code `testPhoneticLayoutsHaveAKeyForEverySymbol` and `testShiftedET41LayoutsKeepTheSymbolKeys` are red. `phoneticLayoutsHaveAKeyForEverySymbol` is green there, because Android had no fault. All are green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [ ] Type the keys on a real large iPad and a small one.
- [x] Merge.
- [ ] Release.
