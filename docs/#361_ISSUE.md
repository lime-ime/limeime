# Issue #361: 華象: roots without a key on iPhone, iPad and Android

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/361
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `a02a04a2`, which also repairs the other layout faults of #359 and #360
- Classification: keys missing in the layout files
- Affected release: LIME 6.1.38
- Platforms: iPhone (`'`), iPad (`'` and `;`), Android (`\`)
- Related: design notes in `docs/HS_KB_ISSUE.md`, section 7
- Last reconciled: 2026-12-25

## Problem statement

The keyboards of 華象 did not have a key for every root: `'` was missing on the iPhone, `'` and `;` on the iPad, and `\` on Android. Characters whose every code needs one of them could not be typed.

## Reproduction and evidence

The codes of 華象 use 46 characters: the letters, the digits and `' , - . / ; = [ \ ]`.

| Platform | Missing | In its place |
|---|---|---|
| iPhone | `'` | `\` |
| iPad, large and small file | `'` and `;` | the full-width ， and ：, which go directly into the text |
| Android | `\` | nothing |

In the table 華象直覺, `'` alone is 我, `;` is 言 and `\` is 、. The key files are what this report proves. The keyboards of 6.1.38 and of the merged code were also opened on 25 December 2026, on emulators and simulators. Nobody has typed on a real device for it. On Android, a long press on `]` gives the root `\` now, and in 6.1.38 it gives `]`. On the iPhone the key at the left of `/` is `\` in 6.1.38 and `'` now. On both sizes of the iPad, 6.1.38 shows the full-width ： and ， where `;` and `'` stand now. The iPads are simulators with iOS 18.1, one of 13 inches and one iPad mini; 6.1.38 is built from its source there.

## Size of the fault

Rows of the four tables of 6.1.38 whose code has the character:

| Table | Rows | `'` | `;` | `'` or `;` | `\` |
|---|---|---|---|---|---|
| 華象直覺 (`hs.zip`) | 190,506 | 21,571 | 18,834 | 38,667 | 116 |
| V1 (`hs1.zip`) | 50,829 | 4,961 | 2,926 | 7,697 | 138 |
| V2 (`hs2.zip`) | 50,827 | 4,961 | 2,926 | 7,697 | 917 |
| V3 (`hs3.zip`) | 64,310 | 6,692 | 5,983 | 12,182 | 139 |

Many characters have a second code. These have none that the keyboard could type:

| Table | iPhone | iPad | Android |
|---|---|---|---|
| 華象直覺 | 651 | 1,316 | 0 |
| V1 | 467 | 998 | 0 |
| V2 | 467 | 998 | 238 |
| V3 | 599 | 1,302 | 1 |

On Android the fault matters most with V2, where `\` is the root 竹 (笆, 笈, 笊).

## Root cause

- iPhone: the converter showed the Android key `'` as `\'`. Commit `e9886db1` of 2 May 2026 took this for `\` and changed the key.
- iPad: the files had the full-width keys ；： and 。， in the places of `;` and `'`, as other input methods have them. For 華象 both characters are roots.
- Android: `lime_hs.xml` had no key `\` from its first version (`a9745109`, 2012).

## Repair

- iPhone: `'` is again at the right of `,`, as on Android.
- iPhone and Android: a long press on `]` gives `\`, and the key shows both characters.
- iPad: `;` is in its old place, with `'` at its right. The key 。， moves to the end of the next row, before the right Shift key.
- `scripts/convert_keyboard_layouts.py` and `scripts/trim_ipad_layout.py` now keep these keys.

## Why no regression test found it

- The tests of 華象 looked only at small and capital letters.
- No test compared a keyboard with the table that it is for. The table itself is right, so its own tests pass.

## Regression tests

| Test | Protects |
|---|---|
| `scripts/test_layout_roots.py` | every root of all four tables has a key or a long press, on Android, iPhone and both iPad files |
| `KeyboardViewControllerTest/testHSLayoutsHaveAKeyForEveryRoot` (iOS) | the 46 characters in the three sizes |
| `HsLayoutRootsTest/everyRootHasAKey` (Android) | the 46 characters |

The native tests are in the gate list, and `database-integrity.yml` runs the script.

## Results

| Run | Result |
|---|---|
| `scripts/test_layout_roots.py` with the old key files (parent of `a02a04a2`) | fails with 40 missing keys in all: 12 of 倚天 41, 4 of 輕鬆, 24 of 華象 |
| The same script with the repaired files | passes |

The 24 missing keys are six for each of the four tables: `\` on Android, `'` on the iPhone, and `'` and `;` in both iPad files.

- On the old code `testHSLayoutsHaveAKeyForEveryRoot` and `HsLayoutRootsTest/everyRootHasAKey` are red. Both are green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [ ] Type the keys on a real iPhone, iPad and Android device.
- [x] Merge.
- [ ] Release.
