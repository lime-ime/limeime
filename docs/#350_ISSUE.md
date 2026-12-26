# Issue #350: Android: a backup over an older, larger file is damaged, and LIME says that it is complete

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/350
- State: **confirmed defect; repaired in pull request #349, which is merged; not in a release yet**
- Repair: commit `3a30f67c`
- Classification: loss of a backup, found in our own review
- Affected release: LIME 6.1.38; the same call is in the code since 6.0.0 (read)
- Platforms: Android 10 and later. The iPhone makes a new file for each backup
- Related: #353 is another fault of backup files
- Last reconciled: 2026-12-25

## Problem statement

If the user chose an existing backup file that is larger than the new backup, LIME said 備份完成. The file could not be restored, and the older backup in it was gone too. The data in LIME stayed.

LIME proposes a new name with the time, so this needs a user who picks the old file. Some apps that store files empty the file themselves; then nothing happens.

## Reproduction and evidence

Seen in LIME 6.1.38 on 25 December 2026, with the released APK on an Android 15 emulator:

1. 資料庫, 備份資料庫, and pick a larger backup that is there already. LIME says 備份完成. The file still has its old length of 7,731,595 bytes, and a ZIP program finds a wrong check sum in `databases/lime.db`.
2. Restore this file. LIME says 還原失敗.

With the merged code, the same steps give a file of 6,300,454 bytes without an error, and LIME says 還原完成.

The old code is master `13400d13` with the pull requests #322, #323, #339, #341, #343 and #348, without the repairs of #349. A few entry points that the tests need were added to it with the old behaviour, so that the tests compile. With this code the tests below were red.

## Root cause

`DBServer.backupDatabase` opened the document with `openOutputStream(uri)`, which means the mode "w". Since Android 10, "w" does not cut an existing file. The end of the old file stayed behind the new content. A ZIP has its list of contents at its end, so a reader found the list of the old file and the content of the new one.

## Repair

`LIMEUtilities.writeDocument` writes backups and exports of tables now:

- It opens the document with "wt" and also sets its length to 0. If the app that stores the file refuses "wt", it uses "w" and does the same.
- If the storage has no size, for example a pipe, and refused "wt", nothing says that the old content goes away. Then LIME writes nothing, keeps the old file and shows an error.
- If writing fails later, the incomplete document is deleted. An error while the file is closed is an error of the backup too. Before, it was only a line in the log.

The message is 沒有產生完整的備份檔。請選擇新的檔名或其他位置，並確認儲存空間足夠。

## Why no regression test found it

- The older test of `backupDatabase(uri)` in `DBServerTest` accepts every result: it catches the errors and ends with `assertTrue(..., true)`.
- The other backup tests write into a new file. No test used a file that already had content.

## Regression tests

All are in `DataSafetyTest` (Android), and the gate requires the class. The tests have their own storage app, which can refuse "wt", ignore the "t", have no size, or break while LIME writes.

| Test | On the old code |
|---|---|
| `backup_overAnOlderLargerFileCanBeRestored` | red: with the usual storage the document kept its old length of 4,604,064 bytes |
| `backup_thatCouldDamageTheOldFileIsRefused` | red: LIME reported no error. The first version of this test had a storage that could not damage anything, so its red result was only another message. It was made stronger and run again |
| `backup_thatFailsNeverSaysThatItIsComplete` | red: the message was another one. With the check of the message left out for one run, it was red because the incomplete file was still there |

## Results

- LIME 6.1.38 in the app: the backup says 備份完成 and the restore fails. The merged code: both work (pictures).
- All three tests are red on the old code and green with the repair.
- iPhone simulator with iOS 18.1, files of #349: all of `LimeTests`, 1,413 passed, 5 skipped, no failure.
- iPhone simulator with iOS 18.1: the 27 required tests with the real keyboard pass. This run was before the repair of #357, which changes only the import of text tables, and before two changes of iOS test files.
- Android 15 emulator, before the repair of #357: 70 tests on the computer, the 201 required tests on the emulator and the 30 with the real keyboard, no failure.
- Android 15 emulator, files of #349: all 110 tests of `DataSafetyTest` and `IntentHandlerTest` pass.

## Still open

- [x] The gate of #349 on GitHub passes on the final files (`5402e5cb`). Android: 20 of 20 on the computer, 209 of 209 on the emulator, 30 of 30 with the real keyboard. iOS: 207 of 207, and 27 of 27 with the real keyboard.
- [x] The same steps in the app with the repair.
- [ ] The same steps with a storage app of a cloud service.
- [x] Merge.
- [ ] Release.

## Known limits

- A file that is damaged already stays damaged.
- If an app that stores files takes "wt" without an error, ignores it and has no size, LIME cannot notice it.
