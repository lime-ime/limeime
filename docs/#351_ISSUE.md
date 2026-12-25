# Issue #351: after the restore of an iPhone backup, the keys of 注音 are read wrongly

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/351
- State: **confirmed defect in two parts. Part 1, the name of the type, is repaired in pull request #349, and part 2, the layout, in #380. Both are merged; not in a release yet**
- Repair: commits `1b41e53b` and `dbf49b41`
- Classification: wrong setting after a restore from the other platform, found in our own review
- Affected release: LIME 6.1.38; the code is the same since 6.1.12 (read)
- Platforms: Android with every type but 標準; iOS with 許氏 (英文) and 倚天 26 鍵 (英文). After the restore of an Android backup, iOS types correctly, but its settings page shows no selected type
- Related: #354 and #355 are other ways to a keyboard that shows one type and reads another
- Last reconciled: 2026-12-25

## Problem statement

A user moves from an iPhone to an Android phone with a backup, or restores it on an iPhone. After that 注音 can show one keyboard and read the keys as those of another one. There are two causes.

1. **The name of the type.** 倚天 41 鍵 is `eten` on Android and `et_41` on iOS. A restore copied the name unchanged. Android did not know it and read the keys as 標準. The page of 注音 then showed 標準 and stored it when it was opened.
2. **The layout.** LIME keeps the type and the layout, the picture of the keys, in two places. A backup that LIME 6.1.38 makes on an iPhone has the type that the user picked, but an older layout, mostly the one of 標準.

## Reproduction and evidence

All runs are from 25 December 2026. Android is an emulator with Android 15; LIME 6.1.38 is the released APK there. The iPhone is a simulator with iOS 18.1; LIME 6.1.38 is built from its source there. A script taps the screen like a user.

The backups are real ones: in LIME 6.1.38 on the iPhone, the type was picked on the page of 注音, and then the button 備份 was used. The backup with 倚天 41 鍵 has the type `et_41`, the one with 許氏 (英文) has `hsu`. Both have the layout `phonetic`, which is the one of 標準, and all 34,833 rows of 注音.

After the restore the keyboard shows 標準 in most cases. The keys that show ㄋㄧˇㄏㄠˇ are `su3cl3` there. "#349" is the merged code without part 2.

| Restored on | Type | Keys on the screen | LIME 6.1.38 | #349 | With part 2 |
|---|---|---|---|---|---|
| Android | 倚天 41 鍵 | 標準 | 你好 | **四與** | the keys of 倚天 41, and `ne3hz3` gives 你好 |
| Android | 許氏 (英文) | 標準 | **死於3生3** | **死於3生3** | the letters, and `nefhwf` gives 你好 |
| iPhone | 倚天 41 鍵 | 倚天 41 | 你好 with `ne3hz3` | 你好 with `ne3hz3` | the same |
| iPhone | 許氏 (英文) | 標準 | **四3生3** | **死於3生3** | the letters, and `nefhwf` gives 你好 |

### The first repair made one case worse

With 倚天 41 鍵 on Android, LIME 6.1.38 showed 標準 and read 標準, because it did not know the name `et_41`. The user had lost the type but could type. The repair in #349 translated the name, so the keys were read as 倚天 41 while the screen still showed 標準. This would have come after a restore, and also after the update of a phone that had restored such a backup before. No release has this state.

The update was done as a user does it. LIME 6.1.38 restored the real backup, and `su3cl3` gave 你好. Then the new version was installed over it.

| | Type | Layout | `su3cl3` |
|---|---|---|---|
| LIME 6.1.38 after the restore | `et_41` | `phonetic` | 你好 |
| #349 in the same state (set by hand) | `et_41` | `phonetic` | 四與 |
| The update to the code with part 2 | `standard` | `phonetic` | 你好 |
| A backup that LIME 6.1.38 made on Android in this state, restored with part 2 | `standard` | `phonetic` | 你好 |

For this update the released APK was signed again with the key of the test build. Android does not install a test build over an app with another key.

## Root cause

The name:

- `PreferenceBackupAdapter` copied `phonetic_keyboard_type` as it was, on both platforms.
- On Android, `LimeDB` knows only its own names. Every other name is read as 標準.
- `ImDetailFragment` looked for the stored name in its list. If it was not there, the first entry stayed selected, and the list stored it.
- The page of the layouts on iOS could also store the code of a layout, for example `phoneticet41` or `et26`. Android did not know these either.

The layout:

- On the iPhone the app and the keyboard each have a database. LIME 6.1.38 makes the backup from the one of the keyboard. The layout is in the table `im`, and changes of this table in the app did not reach the keyboard.
- The type is a setting that both share. So it is right in the backup.
- A restore gives back both as they are. On Android and for 許氏 (英文) and 倚天 26 鍵 (英文) on the iPhone, the keyboard shows the stored layout and reads the keys by the type. For the other types the iPhone always shows the layout of the type.

## Repair

The name:

- `LIMEPreferenceManager.phoneticKeyboardType` (Android) and `PhoneticKeyboardType.normalized` (iOS) translate every name that the other platform can write. The restore stores the names of its own platform.
- Android uses the same translation when it reads the setting.
- The pages of 注音 show the right type and store nothing when they are opened.

The layout, on both platforms:

- After the restore of a backup from an iPhone, a layout of 標準 becomes the one that belongs to the restored type. Every other layout stays, because a user can pick another one on purpose. A backup from Android is not changed.
- New backups of an iPhone have the right layout already: since #349, the app puts its own list of input methods into the backup.

A phone that is in the state of LIME 6.1.38 already, on Android only:

- At each start and after each restore, LIME looks at a stored name of the iPhone. If the keyboard shows 標準, the type becomes 標準, because this is how the user types. With another layout the name becomes the one of Android.
- After that no name of the iPhone is stored, so the next start changes nothing.

In this state the user keeps 標準 and must pick 倚天41鍵 again to get it back. The same is true if the page was opened with the old version after the restore, because 標準 is stored then.

## Why no regression test found it

All tests of the settings in a backup used the type `standard`, which has the same name on both platforms. One iOS test had `eten` in a list of values and did not look at the result for the keyboard. No test restored the type of one platform on the other.

The first repair and its tests missed the layout for one reason: **the backup for the tests was prepared, not made by an iPhone.** It had the type `et_41` with the layout of 倚天 41, as one would expect. The tests of the settings looked only at the type. Only a backup from the button of LIME 6.1.38 showed that the layout is an older one. Now the tests make this pair, with every type. The real files are too large for the repository (6.4 MB each).

## Regression tests

All are in the list of required tests.

| Test | Platform | On the old code |
|---|---|---|
| `PreferenceBackupAdapterTest/restoreGivesThePhoneticTypesOfAnIphoneTheirAndroidNames` | Android | red: `et_41` stays `et_41` |
| `PreferenceBackupAdapterTest/phoneticTypesOfAnIphoneInTheSettingsTypeWithTheRightKeys` | Android | red: the keys are those of 標準 |
| `DataSafetyTest/openPage_keepsThePhoneticTypeOfAnIphone` | Android | red: the page shows 標準 instead of 倚天41鍵 |
| `PreferenceBackupAdapterTest/testRestoreGivesThePhoneticTypesOfAndroidTheirNamesOnIOS` | iOS | red: `eten` stays `eten` |
| `DataSafetyTest/phonetic_restoredIphoneBackupGetsTheLayoutOfItsType` | Android | red with #349: 倚天 41 keeps the layout of 標準 |
| `DataSafetyTest/phonetic_nameOfAnIphoneInAnAndroidBackupKeepsTheReading` | Android | red with #349: 標準 keys are read as 倚天 41 |
| `LimeDBTest/storedPairOfLayoutAndTypeIsRepairedAtTheStart` (more cases) | Android | red with #349: the same after a start |
| `DataSafetyTest/testRestoredIphoneBackupGetsTheLayoutOfItsType` | iOS | red with #349: all five other types keep the layout of 標準 |

`DataSafetyTest/testLayoutThatAPhoneticTableNamesOnPurposeStays` was there before and still passes.

## Results

Part 2, commit `dbf49b41` in #380:

- The four tests of part 2 are red on the merged code and green with the repair.
- Android 15 emulator, all tests: 1,422 passed, no failure. Two tests need a local file and were not run, and six are switched off in the source.
- iPhone simulator with iOS 18.1, all of `LimeTests`: 1,421 passed, 5 skipped, no failure.
- The restores and the update in the app: see the tables above (pictures).
- The gate of #380 on GitHub passes. Android: 20 of 20 on the computer, 220 of 220 on the emulator, 35 of 35 with the real keyboard. iOS: 215 of 215, and 27 of 27 with the real keyboard. The first run for iOS was red in a warm-up before the counted tests: XCUITest lost the process of LIME, which was still running. The second run of the same code passed.

Part 1, #349:

- Its four tests are red on the old code and green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] A backup that the iPhone app made itself, restored on Android and on an iPhone (simulator and emulator).
- [ ] The same with two real devices.
- [x] Merge of part 1.
- [x] Merge of part 2.
- [ ] Release.

## Known limits

- If 標準 was stored by opening the page, LIME cannot know the earlier type.
- If the older layout in an iPhone backup is not the one of 標準 but the one of a third type, it stays. LIME cannot see if the user picked it. This happens only if the user changed the type more than once.
- If a phone already restored a backup with 許氏 or 倚天 26 鍵 with an earlier version, it still shows 標準 and reads the other type. Its state is the same as a layout that a user picked. Picking another type and then the right one repairs it, and so does another restore of the iPhone backup.
