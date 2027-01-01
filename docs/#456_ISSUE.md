# Issue #456: LIME 7: remove 還原預設資料庫, and make a safety copy before 還原 and 合併

**Issue:** https://github.com/lime-ime/limeime/issues/456
**Platforms:** iPhone, iPad, Android, macOS (LIME 7)
**State:** fixed in `lime7`. Decided by the owner on January 1, 2027.

## Problem

- 還原預設資料庫 (iPhone, iPad, Android, Mac) replaces the whole `lime.db` with the supplied one. The learned words, the imported tables and the words added by hand are gone. On iPhone and iPad (`DBServer.restoreBundledDatabase`) and on Android (`SetupImController.startReset`) there is no copy first.
- 還原資料庫 on iPhone and Android makes no copy of the present data. The Mac makes one and keeps three (`SafetyBackup`).
- A damaged `lime.db`: Android sets the file aside and starts with the supplied database (`LimeSQLiteOpenHelper.getWritableDatabase`). There is no earlier copy to go back to.

## Chosen behavior

1. The button 還原預設資料庫 is removed on iPhone, iPad, Android and Mac, with the code that only it uses.
2. LIME makes a safety copy by itself before each 還原 and each 合併, on every platform. It is a backup package of lime-core, so 還原資料庫 can read it. The newest three stay, counted by a number in the name and not by date. After a failed 還原 the new copy does not push out an older one.
3. If the safety copy cannot be made, 還原 does not start and says so, as on the Mac today. The present data does not change.
4. If `lime.db` is damaged, LIME sets the file aside, puts the newest safety copy that opens and passes the check in its place, and tells the user with the date of the copy. If a copy is damaged too, the next older one is tried. Only if no copy is good does LIME use the supplied database, and it says that too.
5. The damaged file stays, so its words may still be read with other tools.

The safety copy before the first sync belongs to the sync and is not part of this issue.

## What stays unchanged

- One `lime.db` and one format. The copies are packages of lime-core. There is no other store.
- 備份資料庫 and 還原資料庫 with a file of the user.
- On the iPhone the keyboard and the app keep their own databases, as today. The copies are made of the database of the app.
- A file of the system that is no LIME database is handled as today.

## Planned tests

| Platform | Test |
|---|---|
| iPhone, Android, Mac | 還原 makes a copy first; the copy brings the old learned word back; only three stay |
| iPhone, Android | The copy cannot be made: nothing changes and the user is told |
| iPhone, Android, Mac | `lime.db` is overwritten with damaged content: LIME starts with the newest good copy and the learned word is there |
| iPhone, Android, Mac | The newest copy is damaged too: the older one is used. No copy: the supplied database, with a notice |
| iPhone, iPad, Android, Mac | The page of the database has no 還原預設資料庫 |

## Why no test found it

The button did what its text says, so its tests passed. No test asked if the user's data can be brought back. The tests above do.

## Result

All points of the chosen behavior are in `lime7`.

| Platform | Test result |
|---|---|
| Android | 40 selected instrumented tests pass on an emulator. Four of them are new and fail without the change. A recovery took 80 to 96 ms |
| iPhone | 57 selected tests pass on a simulator, four of them new |
| Mac | The new tests pass: recovery from a damaged file, and the page without 還原預設資料庫 but with 顯示安全備份 |

- Android keeps the copies in `noBackupFilesDir/backups`. iPhone and Mac keep them in `backups` beside `lime.db`.
- **One exception on the iPhone:** if LIME keeps its database closed after the restore of a wrong file and asks for a backup, 還原 goes on without a safety copy. There is no LIME data to copy then, and 還原 is the only way out.
- The Mac keeps its button 顯示安全備份. iPhone and Android use the copies by themselves and have no list of them.
- Five older Mac tests fail with and without this change, because the supplied database of the app has no input tables and the tests type with them. They pass with a filled database. They have their own issue.

**Not tested:** a real iPhone or Android device, Android 7.1 or older, iOS 16, and the look of the notices on the screen.
