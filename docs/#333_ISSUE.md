# Issue #333: iOS: 輕鬆 (EZ) uses the setting of the 注音 keyboard

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/333
- State: **confirmed defect; repaired with pull request #321, not in a release yet**
- Classification: wrong candidates, found while the key maps of Android and iOS were compared
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, the first iOS release
- Platforms: iOS
- Related: #231 and #263 are also about 輕鬆 on the iPhone, but about the long press of the digit keys. This is another fault.
- Last reconciled: 2026-12-24

## Problem statement

The setting 注音鍵盤類型 belongs to 注音. On iOS, 輕鬆 uses it as well. If 注音 is set to 倚天 41, 倚天 26 or 許氏, the keys of 輕鬆 are translated as if they were 注音 keys, and the search looks for a wrong code.

| Setting of the 注音 keyboard | Characters that 輕鬆 translates wrongly, as single keys |
|---|---|
| 標準 | 0 |
| 倚天 41 | 52: all letters, 13 digits and symbols that are keys of the table, 13 shifted characters |
| 倚天 26 (both variants), 許氏 (both variants) | 30: all letters, `,` `.` `<` `>` |

## Reproduction and evidence

1. Set 注音鍵盤類型 to 倚天 41.
2. Change to 輕鬆 and press `v` (女) and `b` (月).

Seen on the iPhone simulator (iOS 18.1) with the table `Database/ez.zip`, on the present code without the repair. The first candidate:

| Keys | 標準 | 倚天 41 | 倚天 26 | 許氏 |
|---|---|---|---|---|
| `vb` | 好 | searches `e1`: 濟 | searches `e1`: 濟 | searches `f1`: 烯 |
| `oy` | 你 | searches `i.`: 戈, from the first key only | searches `it`: 戒 | searches `.8`: 。, from the first key only |
| `ab` | 明 | searches `81`: 斧 | searches `81`: 斧 | searches `h1`: 第 |

`vb` and `oy` were typed on the screen keyboard, `ab` in an automatic test of the keyboard. The typed keys are shown correctly. Only the search is wrong.

## Affected platforms

- iOS: yes, for everybody who uses 輕鬆 and has chosen another 注音 keyboard than 標準. 注音 does not have to be the active input method.
- Android: not affected. `LimeDB.preProcessingRemappingCode` and `preProcessingForExtraQueryConditions` compare the table with `phonetic` before they use the setting. For 輕鬆 they only translate the shifted keys of the screen keyboard, and `\` is also `` ` ``.

## Root cause

`LimeDB.preProcessingRemappingCode` in `LimeIME-iOS/Shared/Database/LimeDB.swift`: the condition `isPhoneticFamily` contained `table == "ez"`.

The first version of the function used the setting for every table. Commit `c0300da2` (2026-04-20) added the condition, so that 大易 and 行列 do not use the setting any more. It has the same tables as the condition for the shifted keys a few lines below, but without 大易. 輕鬆 belongs there, but not here.

Nothing shows that this was done on purpose: the comment, the message of that commit and the reports in `docs/` do not mention 輕鬆 with this setting, and Android never did it.

## Fix

`table == "ez"` is removed from that condition. The shifted keys of 輕鬆 still work, because they are translated before it.

What stays as it was: 注音 with each setting, and all other tables. The other places that read the setting were checked by reading. They ask for the table `phonetic`, or for the names `et41`, `et_41` and `eten`, which are not tables of LIME.

Commit `6a4f679c`.

## Why no regression test found it

- `LimeDBTest.testLimeDBPreProcessingRemappingCodeKeyboardBranches` of 6.1.38 tests other tables, but only 注音, 大易 and 行列, and never changes the setting. So it could not fail.
- The other tests of that function (`testLimeDBPreProcessingRemappingCode`, `...EdgeCases`, `...Branches`) use only 注音 with the standard keyboard.
- No iOS test of 6.1.38 typed on 輕鬆. The name `ez` stood only in tests of the key names, of a list of tables and of the backup.
- The fault needs a combination: a setting of one input method and the keys of another one. Every test looked at one input method alone.
- Apart from this, a test would not have stopped a pull request: for 6.1.38, GitHub ran no app test of Android or iOS for pull requests.

## Regression tests now

| Test | Platform | Failed on the old code? | Runs on GitHub for each pull request? |
|---|---|---|---|
| `KeyboardViewControllerTest/testEzWritesTheSameWithEveryPhoneticKeyboard`: types on 輕鬆 with the real table and each of the six settings, and compares the candidates of every key | iOS | yes, in a run with only this repair taken back: 濟 or 烯 instead of 好 | after the merge, if GitHub has a Mac: it is in `scripts/ldqp_required_tests.txt` |
| `LimeDBTest/testOnlyPhoneticUsesThePhoneticKeyboardSetting`: the keys of 17 tables with each setting; only 注音 may change | iOS | yes, in the same run, for `ez` and for no other table | the same |

## Verification done and still open

- [x] Read: iOS and Android code, git history, reports in `docs/`.
- [x] The checks of the test list and of weak tests pass.
- [x] Reproduction on the iPhone simulator, with pictures before and after the repair: 標準, 倚天 41, 倚天 26 and 許氏, the same steps. With the repair all four give 好 and 你.
- [x] Both tests fail without the repair and pass with it.
- [x] The complete iOS unit tests with the repair: 1,279 tests, 0 failed, 5 skipped.
- [ ] A real iPhone, and the released app 6.1.38 itself. The condition in its code is the same.

## Known limits

- On Android `\` is also `` ` `` in 輕鬆, on iOS it is not. This is another difference and is not changed here.
- Until the update, 標準 as 注音鍵盤類型 avoids the fault.
