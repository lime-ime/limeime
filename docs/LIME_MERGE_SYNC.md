# Backup, restore and sync in LIME (Android, iPhone, macOS)

The shared design is [DESIGN_MERGE_SYNC.md](../native/lime-core/docs/DESIGN_MERGE_SYNC.md) in lime-core: the file, restore, 合併, the daily run, the user's table rows, removal, what the small file does not carry, and the open questions. **It is the single source. This page has only the LIME parts.** The link works after the submodule `native/lime-core` moves to a commit that has that document. The submodule pin is `0b8545a` today.

**Marks.** **Decided**: the owner said it or confirmed it. **Proposed**: the owner has not answered. **Open**: not decided. **Code**: a fact read in the source. **To build**: does not exist. Nothing was run or tested.

## Off or limited

Nothing on this page is built. With the design as proposed:

- **iPhone without Full Access:** words learned in the keyboard do not leave it, so they are not in the file.
- **iPhone:** no guaranteed daily run.
- **Android:** the system can delay the daily run; a force stop stops it until the app opens. If the process ends during a merge, the uses of that time are lost.
- **macOS:** no run while the input method does not run.
- Uses on two devices are not added: the larger count wins.
- A rejected first result comes back after a sync (a proposed solution is unverified).
- Rows that the user deleted in a table before the record of edits exists come back on a new device.
- Without a network, a restore or a new device has no tables until it is online.
- No clear action travels to other devices.
- The learning that a user clears with a table (import or removal without 還原已學習記錄) comes back with the sync on: no record of it travels.
- A removal of an input method travels by the daily sync, but a later installation does not bring the table to another device: it comes from a download, a backup or an import.
- The storage services and a locked iPhone are not tested.

## 1. Today

- **Code:** `LimeCore.merge` and `LimeCore.writePackage` wrap lime-core (`LimeCore.swift`, `LimeCore.java`). No screen calls a merge.
- **Code:** 備份 writes a ZIP without `manifest.json`, with a copy of `lime.db` and the settings files (`DBServer.java:507-550`, `DBServer.swift:1184-1290`). On the iPhone the keyboard must answer with a copy of its database first (`TableSyncEngine.processBackupExportRequestIfNeeded`).
- **Code:** 還原 needs an entry `lime.db` (`DBServer.java:682`, `DBServer.swift` `restoreDatabase`), so it refuses the new file. Reading the new file is **to build**. Large LIME 6 and present LIME 7 backups stay readable (**Proposed**).

## 2. Screens **[to build]**

| Screen | Content | Mark |
|---|---|---|
| 合併 beside 備份 and 還原 | The texts in the shared design | **Decided** (texts) |
| 同步 page | Off at first; 建立同步檔, 選擇同步檔, 立即同步, 上次同步, the last error, a line that the file has words that the user typed | **Proposed** (labels not approved) |
| After 還原 | Says that sync is paused and why. Not after the setup of a new device from the shared file | **Proposed** (text not written) |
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

## 3.1 Daily check and safety backups

All **Proposed**. The steps are in the shared design.

- The date and size of the shared file, without a download: `COLUMN_LAST_MODIFIED` and `COLUMN_SIZE` on Android, resource values of the picked file on the iPhone, file attributes on the Mac. **Not tested** for any storage service; a service without a usable date needs the download.
- LIME keeps three safety backups. A copy of the database with the model rows is about 40 MB before ZIP (figure of DIME); a package without them is smaller.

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

LIME for macOS is on the branch `jrywu/lime7-macos` (not in `lime7`, not pushed). The facts were read at `2e59fb9a`.

**Code:**

- It is an input method for macOS 13 or later with four methods: 注音, 行列, 倉頡 and 大易 (`Keyboard.swift:4-12`).
- One database, `~/Library/Application Support/LIME/lime.db`. It comes from the database in the app, and a damaged one is renamed, not deleted (`LimeMacCore/Database.swift`). `Remove.command` keeps it.
- 大易 comes from a prepared database at build time. **If the user's `lime.db` has no 大易 table, a start adds it again** (`Database.prepare`, `needsDayi`, `addDayi`).
- A newer model of the app comes into `lime.db` with `lime_model_upgrade`; learning stays.
- lime-core is built with the `backup` feature, but the app calls no merge or package function. It has no backup, restore, sync, table download, 自建 or first setup.
- 設定 opens from the input menu or with Control–Backslash.

**Proposed:**

- A timer in the running input method does the daily run. If it does not run, there is no sync.
- After the first start, the 設定 window opens once and offers the shared file.
- **Removal:** the Mac keeps its built-in 行列, 注音 and 倉頡 when another device removes them, as DIME does. (**Code:** lime-core `876940c` keeps 行列, 行列40, 注音, 倉頡 and 大易 on a Mac, `table_decision.rs:55-65`.) Whether it keeps 大易 stays **Open**. If 大易 is to be removed, the start of the app must not add it again.
- Other tables are used through 自建, which does not exist yet. With several, how the user picks one is **Open**.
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

## 10. Other work in LIME for this lime-core **[to build]**

The submodule of LIME has an older lime-core, so it must move first.

- **Cleared learning of a table.** **Code:** LIME runs its own SQL, the statements of `lime_learn.h`, in the transaction that replaces or empties the table (`LimeLearn.swift:111-112`, `LearnedWords.java:100-101`). They do not raise the change counter of the sync. LIME calls `lime_learning_forget_table` in place of them, or `lime_data_changed` after the commit. The function opens the file itself, so it cannot run inside that transaction (`lime_learn.h:199`). Where the two must be one transaction, LIME keeps its statements and either calls `lime_data_changed` or runs the counter statement of `lime_files.h:251-255` in the same transaction, which is safer against a stop.
- **A next word with a line break** is shown with a visible sign and committed unchanged.
- **Removal and installation of an input method.** Android, iPhone and macOS call `lime_table_decide` at each installation and removal by the user: before the rows come at an installation, also an import over a present table, and after the rows went away at a removal (`lime_files.h:169-183`). Not for a merge, a restore, 還原預設資料庫 or a table of the first start. The call alone starts a sync. No LIME app calls it today.
- **The "removed" lines.** After `lime_bridge_merge` and `lime_merge_files`, a line with the name and "removed" names each input method that went away. Android, iPhone and macOS then read their list of input methods again (`lime_files.h:238-241`). On the iPhone the keyboard must get the new list too (section 6.3).
