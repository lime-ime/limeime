# Merge and sync in LIME (Android, iPhone, macOS)

The shared design is in [DESIGN_MERGE_SYNC.md](../native/lime-core/docs/DESIGN_MERGE_SYNC.md). This page has only what LIME does. The link works after the submodule `native/lime-core` moves to a commit that has that document.

Marks: **[exists]**, **[to build]**, **[not tested]**, **[open]**.

## 1. Today

- The submodule pin is `0b8545a`. The design needs lime-core `393f5ce` or later.
- `LimeCore.merge` and `LimeCore.writePackage` wrap lime-core (`LimeCore.swift`, `LimeCore.java`) **[exists]**. No screen calls a merge.
- 備份 writes a ZIP **without `manifest.json`**. Android takes `databases/lime.db` out of a lime-core package and zips it again (`LimeDB.writeBackup`, `DBServer.backupDatabase`). On the iPhone the keyboard copies its own database and the app zips it (`requestKeyboardBackup`, `TableSyncEngine.processBackupExportRequestIfNeeded`), so it needs a keyboard that answers.
- So **lime-core refuses each present LIME backup** for a merge, also from LIME 7 test apps.

## 2. All three platforms **[to build]**

- 合併 (proposed label) beside 備份 and 還原.
- 備份, the safety backup and the bridge file are the package of `lime_package_write`, from the app database, with the settings.
- A 同步 page (proposed): off at first, 建立同步檔 and 選擇同步檔 (proposed), 立即同步, 上次同步, the last error, and the privacy text.

## 3. Android **[to build]**

- One database, one app process. One WorkManager job each day, a run when the app opens, and 立即同步. Android can delay the job (battery saver, a force stop stops it until the next open).
- The bridge is a document from the system picker, with a persisted read and write permission.
- Merge: copy the live file with the SQLite of lime-core only, merge the copy, and swap it under `FILE_LOCK` of `LimeDB`. The swap is like `restoreFrom`, but without `lime_learning_restored`.
- **Learning during a merge:** from the copy to the swap, the keyboard reads the live file and keeps all its writes (learned batches and score changes) in memory. It writes them after the swap. A batch stays valid after a merge. **If Android ends the process in this time, those uses are lost.**
- After the swap: clear the caches. `buildActivatedIMList` in `LIMEService` reads `im`, so a new table appears with the `disable` value of its source.

## 4. iPhone

The keyboard has its database (hot), the app has its database (cold). The exchange between them stays. Only cold and the bridge are part of the sync.

### 4.1 Triggers

| | With Full Access | Without Full Access |
|---|---|---|
| Keyboard closes | Sends its learning to cold (`flushPendingLearning`, `lime_learn_transfer`) **[exists]**. If the last sync is older than one day, asks iOS for a background run **[to build]**. | Nothing leaves the keyboard |
| Who can ask for a run | Keyboard and app | Only the app |
| Words learned in the keyboard | Reach the bridge | **Do not leave the keyboard** |
| Merged words from other devices | Arrive when the keyboard opens (`lime_learn_take`) **[exists]** | Arrive too **[exists]** |

`BGTaskScheduler` accepts a request from a keyboard with open access; Apple's page for `BGTaskScheduler.Error.Code.unavailable` names a missing open access as a reason for the error. Only the app is launched **[not tested]**. The app asks for its next run in each run. The app can never read the keyboard database.

iOS gives **no guarantee of a daily run**. A force quit of the app, Background App Refresh off, Low Power Mode and rare use reduce the runs. LIME promises no interval before a one-week trial on a real iPhone.

The background identifiers and modes are not in the `Info.plist` files today **[to build]**.

### 4.2 The merge into cold **[to build]**

1. Take `keyboard.flush.lock` (`KeyboardFlushLock`) and hold the database of the app (`DBServer.alone`).
2. Copy cold, merge the copy, check it.
3. Swap it in with the existing `replaceLiveDatabase` and `isOtherData: false`. Do not use `installRestoredDatabase`: it gives a new epoch, and the keyboard would replace its database as after a restore.
4. Release the lock, then publish (`ColdPublisher`).

The keyboard asks for the lock without a wait. While the app holds it, the keyboard sends nothing, and its waiting words stay in hot. It sends them after the next close, into the new file. So words that it learns during a merge are in the result. In the app, edits wait.

The background run must cancel the merge (the progress callback) and release the lock when iOS says that the time ends. iOS can stop an app that is suspended with a lock in the shared folder **[not tested]**.

The restore path sets complete file protection on its files. A run on a locked iPhone cannot read such a file. The sync files need a protection that allows a background run **[not tested]**.

### 4.3 What the keyboard must get **[to build]**

- Learned rows: `lime_learn_take`, no other step.
- Changed tables: mark each table from the merge report as replaced (`DBServer.markTableReplaced`). Today such a replacement keeps the waiting row learning of `related` only (`TableSyncEngine.applyFencedTable`); after a merge it must keep it for each table.
- New tables: record them as an install does, and publish `im.json`. Call `syncIMActivatedState`.

## 5. macOS **[to build]**

This repository has no LIME for macOS yet. lime-core has the C functions ([DESIGN_MACOS_DESKTOP.md](../native/lime-core/docs/DESIGN_MACOS_DESKTOP.md)).

- One database, no hot and cold. A timer in the running input method does the daily run. If the input method does not run, no sync runs.
- Learning during a merge: as on Android.
- 行列, 倉頡, 注音 and 大易 have their own places and use the tables of macOS. Each other table is used through 自建 (decided). The synced table keeps its own name in `lime.db`; 自建 must be able to read it. With several such tables, how the user picks one is **[open]**.

## 6. Storage services

Picking and reading a file from iCloud Drive, OneDrive or Google Drive is what 還原 uses today. A write to the same picked file later, and in the background, is **[not tested]** for each service on Android and iPhone. A service that fails here does not work for the daily sync, and the page must show the error.

## 7. App Review

Rule 4.4.1 says that a keyboard must "collect user activity only to enhance the functionality of the user's keyboard extension on the iOS device", and must work without Full Access. The design: the sync is off by default, the user turns it on, the data goes only to the user's own storage, and the keyboard works without it. Apple can still see the sync as a use outside this rule. This is a risk until a review.

## 8. Platform tests

In addition to the shared tests:

| Platform | Test |
|---|---|
| iPhone | Type during a merge in cold. Stop the app in each step. Locked phone. Full Access off, then on. Force quit and Background App Refresh off. One week of daily use, with the times of the runs. |
| iPhone | A table that arrives by sync appears in the keyboard, and waiting row learning stays. |
| Android | Type during a merge. Stop the process during a merge. Battery saver. Permission of the file after a restart. |
| macOS | Input method not running for days. A table that 自建 reads. |
| Each | Each storage service: write the same file, in the background, and offline. |
| Pairs | Android and iPhone, Android and macOS, iPhone and macOS, each with DIME |
