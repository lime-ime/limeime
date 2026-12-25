# Issue #355: another keyboard layout changes how the 注音 keys are read

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/355
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `1b41e53b`
- Classification: wrong characters after a change in the settings
- Affected release: LIME 6.1.38
- Platforms: Android and iOS, with opposite faults
- Related: #351 and #354 are other ways to a keyboard that shows one type and reads another
- Last reconciled: 2026-12-25

## Problem statement

The type of 注音 says how LIME reads the keys. The layout says what the keyboard shows.

- iOS: picking a layout also stored the code of the layout as the type. With 許氏 and LIME 預設鍵盤, LIME then read the keys as 標準.
- Android: picking a layout with the symbols of 許氏 or 倚天 did not change the type. The keys showed 許氏, and LIME read them as 標準.

## Reproduction and evidence

Seen in LIME 6.1.38 on 25 December 2026. On the iPhone it was the source of 6.1.38, built for a simulator with iOS 18.1: 許氏 (英文), then the layout LIME 預設鍵盤, then the keys `nefhwf` of 你好 in 許氏. The line above the keys shows ㄙㄍㄑㄘㄊㄑ, the symbols of 標準, and the candidates are 四 死 思. On the page of 注音 the line 鍵盤類型 is empty. With the merged code the same steps give 你好.

On Android the test `pickedLayoutIsReadAsItsKeysShow` shows the fault: after 注音倚天41鍵 was picked with the type 標準, LIME still translated the keys with the table of 標準. In LIME 6.1.38, the released APK on an Android 15 emulator, the layout 注音許氏鍵盤 was picked with the type 標準: the keys show 許氏, and `nefhwf` gives 四. With the merged code the type becomes 許氏 (符號鍵盤), and `nefhwf` gives 你好.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. A few entry points that the tests need were added to it with the old behaviour, so that the tests compile.

## Root cause

- iOS: `KeyboardPickerView` set `phoneticKeyboardType` to the code of the layout. `lime` and `limenum` are no types, and an unknown type is read as 標準. The page of 注音 also set a layout for every change of the type, so it would have replaced the picked layout.
- Android: `setIMKeyboard` stored only the layout.

## Repair

Both platforms use the same rule (`PhoneticKeyboardType` on Android, `ManageImController.phoneticType` on iOS):

- Only the four layouts with 注音 symbols stand for a type, and picking one sets it.
- Every other layout keeps the type. 倚天 26 鍵 (符號) and 許氏 (符號) become (英文), because the symbol types always show their own layout on iOS. The keys are read in the same way.
- Android repairs a stored pair at the start if the keyboard shows 倚天 or 許氏 and LIME reads another type. It does not touch the layout of 標準, because until 6.1.38 every download of 注音 set it (#354).

## Why no regression test found it

- The tests of the types set the type directly and then typed. They never picked a layout.
- The tests of `setIMKeyboard` compared only the stored layout.
- On iOS, the only test that names `KeyboardPickerView` reads its source text and not what it stores.

## Regression tests

All are in the list of required tests.

| Test | Platform | On the old code |
|---|---|---|
| `LimeDBTest/pickedLayoutIsReadAsItsKeysShow` | Android | red: the keys are those of 標準 |
| `LimeDBTest/storedPairOfLayoutAndTypeIsRepairedAtTheStart` | Android | red: 標準 stays with the layout of 許氏 |
| `PhoneticKeyboardTypeTest`, three tests | Android | they test a new class, so there is no old code for them |
| `LDQPHostUITest/testHsuWithAnotherLayoutIsStillReadAsHsu`, with the real keyboard | iOS | red: no 你好 for `nefhwf` |
| `ManageImControllerTest/testLayoutNeverChangesHowPhoneticKeysAreRead`, `.../testPickedLayoutStoresThePhoneticType` | iOS | red, with the old rule put into the new function |
| `ManageImControllerTest/testPickedLayoutIsShown` | iOS | green, a control |

## Results

- LIME 6.1.38 in the app, on the iPhone simulator and on the Android emulator: the keys of 許氏 are read as 標準. The merged code reads them as 許氏 (pictures).
- The tests are red on the old code, except the control and the tests of the new class, and all are green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] The steps in the app on Android.
- [ ] The steps on an iPad.
- [x] Merge.
- [ ] Release.

## Known limits

- iOS did not keep the earlier type, so an affected user must pick the type again.
- 倚天 41 鍵 always shows its own layout on iOS. Another layout has no effect there. Android shows the picked one.
- Android does not repair the layout of 標準 with the type 許氏 or 倚天, see above.
