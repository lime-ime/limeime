# Issue #351: after the restore of an iPhone backup, 注音 倚天 41 鍵 is read as 標準 (Android)

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/351
- State: **confirmed defect; repaired in pull request #349, not merged and not in a release yet**
- Repair: commit `1b41e53b`
- Classification: wrong setting after a restore from the other platform, found in our own review
- Affected release: LIME 6.1.38; the code is the same since 6.1.12 (read)
- Platforms: Android. In the other direction iOS types correctly, but its settings page shows no selected type
- Related: #354 and #355 are other ways to a keyboard that shows one type and reads another
- Last reconciled: 2026-12-24

## Problem statement

The type of the 注音 keyboard has another name on each platform for 倚天 41 鍵: `eten` on Android and `et_41` on iOS. A restore copied the name unchanged. Android did not know it and read the keys as those of 標準. The page of 注音 then showed 標準 and stored it when it was opened.

## Reproduction and evidence

Seen in the app with the old code on the Android 15 emulator, with a backup made for the test that says it is from iOS and has the type `et_41`: LIME says 還原完成, and the page of 注音 shows 標準.

What the keys give was not typed by hand. A test on the old code shows it: with `et_41`, LIME translated the keys with the table of 標準.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. A few entry points that the tests need were added to it with the old behaviour, so that the tests compile. LIME 6.1.38 itself was not run.

## Root cause

- `PreferenceBackupAdapter` copied `phonetic_keyboard_type` as it was, on both platforms.
- On Android, `LimeDB` knows only its own names. Every other name is read as 標準.
- `ImDetailFragment` looked for the stored name in its list. If it was not there, the first entry stayed selected, and the list stored it.
- The page of the layouts on iOS could also store the code of a layout, for example `phoneticet41` or `et26`. Android did not know these either.

## Repair

- `LIMEPreferenceManager.phoneticKeyboardType` (Android) and `PhoneticKeyboardType.normalized` (iOS) translate every name that the other platform can write. The restore stores the names of its own platform.
- Android uses the same translation when it reads the setting. So a phone that has restored such a backup already types correctly after the update, without another restore.
- The pages of 注音 show the right type and store nothing when they are opened.

If the page was opened with the old version after the restore, 標準 is stored already. The user must pick 倚天41鍵 again.

## Why no regression test found it

All tests of the settings in a backup used the type `standard`, which has the same name on both platforms. One iOS test had `eten` in a list of values and did not look at the result for the keyboard. No test restored the type of one platform on the other.

## Regression tests

All are in the list of required tests.

| Test | Platform | On the old code |
|---|---|---|
| `PreferenceBackupAdapterTest/restoreGivesThePhoneticTypesOfAnIphoneTheirAndroidNames` | Android | red: `et_41` stays `et_41` |
| `PreferenceBackupAdapterTest/phoneticTypesOfAnIphoneInTheSettingsTypeWithTheRightKeys` | Android | red: the keys are those of 標準 |
| `DataSafetyTest/openPage_keepsThePhoneticTypeOfAnIphone` | Android | red: the page shows 標準 instead of 倚天41鍵 |
| `PreferenceBackupAdapterTest/testRestoreGivesThePhoneticTypesOfAndroidTheirNamesOnIOS` | iOS | red: `eten` stays `eten` |

## Results

- The old code in the app: the restore succeeds and the page shows 標準 (pictures).
- All four tests are red on the old code and green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [ ] A backup from a real iPhone, restored on a real Android phone.
- [ ] Merge and release.

## Known limits

- If 標準 was stored by opening the page, LIME cannot know the earlier type.
