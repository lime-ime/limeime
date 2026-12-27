# Backup, restore and sync in LIME (Android, iPhone, macOS)

The shared design is [DESIGN_MERGE_SYNC.md](../native/lime-core/docs/DESIGN_MERGE_SYNC.md) in lime-core: the file, restore, 合併, the daily run, the user's table rows, removal, what the small file does not carry, and the open questions. **It is the single source. This page has only the LIME parts.** The link works after the submodule `native/lime-core` moves to a commit that has that document. The submodule pin is `0b8545a` today.

**Marks.** **Decided**: the owner said it or confirmed it. **Proposed**: the owner has not answered. **Open**: not decided. **Code**: a fact read in the source. **To build**: does not exist. Nothing was run or tested.

## 1. Today

- **Code:** `LimeCore.merge` and `LimeCore.writePackage` wrap lime-core (`LimeCore.swift`, `LimeCore.java`). No screen calls a merge.
- **Code:** 備份 writes a ZIP without `manifest.json`, with a copy of `lime.db` and the settings files (`DBServer.java:507-550`, `DBServer.swift:1184-1290`). On the iPhone the keyboard must answer with a copy of its database first (`TableSyncEngine.processBackupExportRequestIfNeeded`).
- **Code:** 還原 needs an entry `lime.db` (`DBServer.java:682`, `DBServer.swift` `restoreDatabase`), so it refuses the new file. Reading the new file is **to build**. Large LIME 6 and present LIME 7 backups stay readable (**Proposed**).

## 2. Screens **[to build]**

| Screen | Content | Mark |
|---|---|---|
| 合併 beside 備份 and 還原 | The texts in the shared design | **Decided** (texts) |
| 同步 page | Off at first; 建立同步檔, 選擇同步檔, 立即同步, 上次同步, the last error, a line that the file has words that the user typed | **Proposed** (labels not approved) |
| Report | Each table that could not come, by name | **Proposed** |
| First setup on a new device | Offers the shared file before the other steps | **Proposed** |
| Removed by another device | Names the input method and offers the safety backup | **Proposed** |
| Newer format | Asks the user to update LIME (**Decided**); the text is not written | |

- **Code:** the 設定 tab of both phones has 尚未安裝任何輸入法 and 安裝輸入法 (`SetupFragment`, `SetupTabView`). The new action goes before them.
- **Proposed:** if the removed input method is the active one, the keyboard changes to the first enabled one, as `syncIMActivatedState` and `ensureActiveIMInActivatedList` do today.

## 3. Password **[to build]**

- **Decided:** a ZIP password for backup, restore and sync, optional, off by default.
- **Proposed:** a warning before it is set; a changed password pauses the sync and the app asks again; safety backups have none.
- **Proposed:** the iPhone and the Mac keep the sync password in the Keychain (on the iPhone for the app only, readable after the first unlock), Android protects it with the Keystore. It is never in `lime.db`, synced settings or logs.

## 4. Downloads **[to build]**

- **Decided:** input tables come from GitHub, as in `LIME_TABLE_UPDATE.md` (branch `jrywu/docs-table-update`).
- **Proposed:** 還原 and a new device download the tables of the list with the present download code (`SetupImController.downloadAndImportZippedDb`, `IMStoreView.download`), then apply the user's rows. The apps record if a table was downloaded or imported.
- **Proposed:** the download works in the app only, never in the keyboard.

## 5. Android **[to build]**

All **Proposed**.

- One WorkManager job each day, a run when the app opens, and 立即同步. Android can delay the job; a force stop stops it until the app opens.
- The shared file is a document from the system picker, with a persisted read and write permission.
- Merge into a copy of `lime.db` and swap it under `FILE_LOCK` of `LimeDB`, without `lime_learning_restored`. From the copy to the swap the keyboard keeps its writes in memory. **If Android ends the process then, those uses are lost.**
- The safety backup comes first. After the swap, clear the caches.

## 6. iPhone

All **Proposed** or **to build**; facts of today are marked.

The keyboard has its database (hot), the app has its database (cold). The exchange between them stays. Only cold and the sync file are part of the sync.

### 6.1 Triggers

| | With Full Access | Without Full Access |
|---|---|---|
| Keyboard closes | Sends its learning to cold (`flushPendingLearning`, `lime_learn_transfer`) (**Code**). If the last sync is older than one day, asks iOS for a background run **to build**. | Nothing leaves the keyboard |
| Who can ask for a run | Keyboard and app | Only the app |
| Words learned in the keyboard | Reach the sync file | **Do not leave the keyboard** |
| Merged words from other devices | Arrive when the keyboard opens (`lime_learn_take`) (**Code**) | Arrive too (**Code**) |

`BGTaskScheduler` accepts a request from a keyboard with open access; Apple's page for `BGTaskScheduler.Error.Code.unavailable` names a missing open access as a reason for the error. Only the app is launched **[not tested]**. The app asks for its next run in each run. The app can never read the keyboard database.

iOS gives **no guarantee of a daily run**. A force quit of the app, Background App Refresh off, Low Power Mode and rare use reduce the runs. LIME promises no interval before a one-week trial on a real iPhone.

The background identifiers and modes are not in the `Info.plist` files today **to build**.

### 6.2 The merge into cold **[to build]**

1. Make the safety backup. Take `keyboard.flush.lock` (`KeyboardFlushLock`) and hold the database of the app (`DBServer.alone`).
2. Copy cold, merge the copy, check it.
3. Swap it in with the existing `replaceLiveDatabase` and `isOtherData: false`. Do not use `installRestoredDatabase`: it gives a new epoch, and the keyboard would replace its database as after a restore.
4. Release the lock, then publish (`ColdPublisher`).

The keyboard asks for the lock without a wait. While the app holds it, the keyboard sends nothing, and its waiting words stay in hot. It sends them after the next close, into the new file. So words that it learns during a merge are in the result. In the app, edits wait.

The background run must cancel the merge (the progress callback) and release the lock when iOS says that the time ends. iOS can stop an app that is suspended with a lock in the shared folder **[not tested]**.

The restore path sets complete file protection on its files. A run on a locked iPhone cannot read such a file. The sync files need a protection that allows a background run **[not tested]**.

### 6.3 What the keyboard must get **[to build]**

- Learned words and phrases: `lime_learn_take` (**Code**), without Full Access too.
- Removed words and pairs: whether the take brings them is **not checked**.
- Changed tables (user rows, 合併): mark each as replaced (`DBServer.markTableReplaced`), keep its waiting row learning (**Code:** today only for `related`, `TableSyncEngine.applyFencedTable`), publish `im.json`, call `syncIMActivatedState`.
- Words that wait in the keyboard must reach the app before the file is written. **Without Full Access they cannot**, so they are not in the file.

## 7. macOS **[to build]**

This repository has no LIME for macOS. All **Proposed**.

- One database. A timer in the running input method does the daily run; if it does not run, there is no sync.
- There is no first setup today. After the first start, the 設定 window opens once and offers the shared file.
- **Removal:** the Mac keeps its built-in 行列, 注音 and 倉頡 when another device removes them, as DIME does. 大易 is **Open**.
- 行列, 倉頡, 注音 and 大易 use the tables of macOS; other tables are used through 自建. With several, how the user picks one is **Open**.
- Rows that 合併 adds go after the present rows of the same code, so that no candidate moves. This needs work in lime-core.

## 8. File access and App Review

- **Not tested:** writing the same picked file later and in the background, for iCloud Drive, OneDrive, Google Drive and a local folder, on Android and iPhone. A service that fails cannot carry the daily sync, and the page shows the error.
- **Not tested:** file protection on a locked iPhone. The restore path sets complete protection today, which a background run cannot read.
- App Review rule 4.4.1: a keyboard collects user activity only to enhance the keyboard on the device, and works without Full Access. The sync is off by default, goes only to the user's own storage, and the keyboard works without it. Apple can still refuse it. This is a risk until a review.

## 9. Platform tests

Added to the tests of the shared design. All **to build**.

| Platform | Test |
|---|---|
| iPhone | Type during a merge. Stop the app at each step. Locked phone. Full Access off, then on. Force quit and Background App Refresh off. One week of daily use, with the times of the runs |
| iPhone | A table that arrives by 還原 or 合併 appears in the keyboard; waiting learning stays |
| Android | Type during a merge. Stop the process. Battery saver. Permission of the file after a restart |
| macOS | Input method not running for days. A table that 自建 reads |
| Each | Each storage service: write the same file, in the background, and offline |
| Each | A new device from the file: with and without a network, and with a password |
| Pairs | Android and iPhone, Android and macOS, iPhone and macOS, each with DIME |
