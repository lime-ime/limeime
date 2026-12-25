# Issue #376: a keyboard covers the import buttons when the import page opens (iPhone)

## Current status

- Issue: [#376](https://github.com/lime-ime/limeime/issues/376)
- State: **confirmed on the iPhone simulator with 6.1.38 and with the code of LIME 6; repaired and tested on a local branch; not merged**
- Repair: branch `fix/import-page-keyboard`, commit `2e126171`
- Classification: a tap that does nothing. No data of the user is lost.
- Affected releases: 6.1.28 to 6.1.38, from the code. 6.1.38 was run, the older ones were not. 6.1.27 does not have this code.
- Platforms: iOS. The iPad has the same code and was not run. Android does not have this code.
- Last reconciled: 2026-12-25

## Problem statement

As soon as one input method is installed, a keyboard comes up by itself each time the page 下載 / 匯入輸入法 opens. If the LIME keyboard is not switched on in iOS, it is the English keyboard, and it stays for about 3 seconds. It covers the lower part of the page. A tap on 匯入 .limedb there goes to the keyboard, and no file picker opens. A second tap works after the keyboard is gone.

This looks as if the import stops working after the first file. It does not: the file picker is not involved.

## Evidence

iPhone simulator, iOS 18.1, screen height 874. LIME was not in the keyboard list of iOS, and 注音 was installed. The tap was at height 606.

| Version | Keyboard after the page opened | First tap on 匯入 .limedb | Second tap |
|---|---|---|---|
| 6.1.38, two fresh installations | on the screen | nothing, 2 of 2 | picker opens, 2 of 2 |
| LIME 6 (`1bc68eb5`), two fresh installations | on the screen, from height 538 | nothing, 2 of 2 | picker opens, 2 of 2 |
| LIME 6 (`1bc68eb5`), simulator with an external keyboard | below the edge of the screen | picker opens, 7 of 7 | not needed |

- The log of the app shows it: the text field of 1 × 22 points gets the focus 0.8 seconds after the page opens, and loses it 2.6 seconds later.
- Leaving the page does not help, because the next visit calls the keyboard again. No restart is needed.
- With the LIME keyboard on, nine files were imported one after the other, and the picker opened each time.

## Root cause

- After an import, `IMInstallView` focuses an invisible text field for a moment. This calls the LIME keyboard, which then takes the new table. The field loses the focus when LIME reports that it is done, or after 3 seconds.
- The page did this at each change of `IMDownloadManager.installedTables`. That list is empty when the page opens and is filled a moment later. So the first reading looked like an installation.
- The page did not check whether the LIME keyboard is switched on. Without it, iOS shows another keyboard, no report comes, and the full 3 seconds pass.

## Fix

- `IMDownloadManager.tableChanges` counts only changes after the first reading. The page calls the keyboard only when this number changes.
- The keyboard is not called if LIME is not in the keyboard list of iOS. The check is the one that the page 設定 uses already; it moved to `SetupDetection.isKeyboardInSystemList()`.
- After an import with the LIME keyboard on, the keyboard is called as before.

What stays: if LIME is switched on but the user last used another keyboard, iOS shows that one after an import, for up to 3 seconds. This is from the code; it was not run. The page 資料庫 calls the keyboard in the same way after a restore, not when it opens. It was not changed.

## Why no regression test found it

- No test opened this page and looked for a keyboard.
- The tests with the real keyboard switch LIME on first. Then the keyboard leaves as soon as it is done.
- The simulator often takes the keyboard of the Mac as an external keyboard and shows none on the screen. A test by hand then passes also with the fault: this happened in this check at first.

## Regression tests now

- `ImportPageKeyboardTest.testOpeningTheImportPageDoesNotCallTheKeyboard`
- `ImportPageKeyboardTest.testImportCallsTheKeyboardOnce`: with no table before, and with one
- `ImportPageKeyboardTest.testImportDoesNotCallAnotherKeyboard`

They open the real page in a window and count how often its invisible field gets the focus. This does not depend on an external keyboard. The first two are in the required list of the gate. The third is not, because it skips itself on a simulator where LIME is switched on.

## Results

iPhone simulator, iOS 18.1. "Old code" is the repaired branch with the old call of the keyboard put back.

| Check | Old code | Repaired code |
|---|---|---|
| `testOpeningTheImportPageDoesNotCallTheKeyboard` | fails, 1 call instead of 0 | passes |
| `testImportCallsTheKeyboardOnce` | fails, no new call after the import, because the field still has the focus from the opening | passes |
| `testImportDoesNotCallAnotherKeyboard` | fails, 1 call instead of 0 | passes |
| By hand, two fresh installations: keyboard when the page opens | on the screen (6.1.38) | none, 2 of 2 |
| By hand: first tap on 匯入 .limedb | nothing (6.1.38) | picker opens, 2 of 2 |

- The three tests ran 8 times in a row on the repaired code, 24 of 24 passed. An earlier version of `testImportCallsTheKeyboardOnce` failed once in four runs, on a busy Mac, in the first case after the start of the app. It used fixed waiting times. Now it waits for each step. The exact reason of that one failure was not found.
- The complete iPhone unit suite with the repair: 1,423 passed, 5 skipped, no failure. All 216 required tests passed. It ran before the last change, which touches only these tests and makes one property of `IMDownloadManager` readable for them.
- The suite with the real keyboard (`ios-host`) was not run with this repair.

## Still open

- [ ] Merge and release.
- [ ] Check once on a real iPhone and on an iPad.
