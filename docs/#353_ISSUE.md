# Issue #353: a backup that was unpacked and packed again loses its settings in a restore

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/353
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `3a30f67c`
- Classification: incomplete restore, found in our own review
- Affected release: LIME 6.1.38
- Platforms: Android and iOS
- Related: #350 is another fault of backup files. Design: `docs/DB_BAK_RES.md`
- Last reconciled: 2026-12-25

## Problem statement

A computer or a browser can unpack a backup by itself. If the user packs the folder again, all names in the ZIP start with the folder, for example `LimeBackup/databases/lime.db`.

- LIME 6.1.38 restores the words of such a file. If the backup is from the other platform, it leaves out the settings and says nothing. This is confirmed on Android. For the iPhone it is only read in the code.
- The code for the next version, before this repair: Android did the same, and iOS refused the whole file with 備份檔內找不到 lime.db. No release has had this version of iOS.
- If the ZIP had two databases, Android took the last one and iOS the first one (6.1.38, read). Neither said anything.

## Reproduction and evidence

The tests below, with files in the three forms that they name.

LIME 6.1.38 itself was run on 25 December 2026, with the released APK on an Android 15 emulator, and the merged code with the same steps. The backup was prepared for this run: a backup file of an iPhone with the type 許氏 (英文). The app of the iPhone did not make it. It was unpacked and packed again with its folder. Both versions say 還原完成, and the words of the backup are there. In 6.1.38 the type of 注音 is 標準 afterwards. With the merged code it is 許氏 (英文).

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. A few entry points that the tests need were added to it with the old behaviour, so that the tests compile.

## Root cause

- For `lime.db`, Android compared only the last part of the name. For `preferences/lime_prefs.json` it compared the whole name, so one more folder was enough to miss the settings. 6.1.38 on iOS did the same.
- The repair of an earlier fault on iOS made the comparison of `lime.db` exact too. It took over the names that LIME itself writes, and not those of a file that was packed again.
- `shared_prefs.bak`, the other file with settings, is only for the same platform. So a backup of the same platform kept its settings.

## Repair

- Both apps compare the end of the name for the database and for the settings.
- The additional files of a Mac (`__MACOSX`, names that start with `._`) are not used.
- If there is more than one `lime.db`, both refuse the file: 檔案內有兩個以上的 lime.db，無法確定要還原哪一個. The present data stay.

## Why no regression test found it

`testRestoreAcceptsTheNamesOfAllVersionsOfLime` (iOS) tests only the three names that LIME has written. The Android tests of a restore use only `databases/lime.db`. No test had a folder before the names, and no test compared the settings after such a restore.

## Regression tests

All are in `DataSafetyTest`, and the gate requires the class. The names in the tests are `LimeBackup/lime.db`, `備份/2026/databases/lime.db` and a form with backslashes, each with its settings and with the additional files of a Mac.

| Test | Platform | On the old code |
|---|---|---|
| `restoreAcceptsABackupThatWasPackedAgain` | Android | red: the words are there, the setting is missing |
| `restoreRefusesTwoDatabasesInOneFile` | Android | red: LIME gave no error |
| `testRestoreAcceptsABackupThatWasPackedAgain` | iOS | red: no database found, for all three forms |
| `testRestoreRefusesTwoDatabasesInOneFile` | iOS | red: with two of the three files LIME took one of the databases and reported a success. The third was refused, but with the message that there is no database |

## Results

- LIME 6.1.38 in the app on Android: the words are restored, the type of 注音 is not. The merged code restores both (pictures).
- All four tests are red on the old code and green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] A restore of such a file in the app on Android.
- [ ] The same on an iPhone.
- [x] Merge.
- [ ] Release.

## Known limits

- A ZIP with several backups must be unpacked by the user.
