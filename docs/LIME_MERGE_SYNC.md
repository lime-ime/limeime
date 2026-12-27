# Merge and sync in LIME (Android, iPhone, macOS)

The shared design is in [DESIGN_MERGE_SYNC.md](../native/lime-core/docs/DESIGN_MERGE_SYNC.md). This page has only what LIME does. Where that document differs from this page, this page counts. The link works after the submodule `native/lime-core` moves to a commit that has that document.

Marks: **[exists]**, **[to build]**, **[not tested]**, **[open]**. Line numbers are of lime-core `393f5ce`.

One engine (lime-core) and one `lime.db` format on all platforms.

## The design

The owner confirmed it on 2026-12-28.

| What | How it gets to a device |
|---|---|
| Input tables | Each device downloads them from GitHub (`LIME_TABLE_UPDATE.md` on branch `jrywu/docs-table-update`). **The daily sync does not carry them** |
| Base language model | Inside the app's `lime.db`. GitHub is never the base of the sync |
| What LIME learned from the user | One small sync file (the bridge file) |
| A backup of everything | 備份, 還原 and 合併 |

### Base language model **[to build]**

- The base model has its own version.
- A retrain is a new base. Seasonal hot words or score changes are a small delta of the base. How a delta reaches a device is not said **[open]**.
- An upgrade replaces the prebuilt data and keeps the learning. lime-core renews the model of a newer shipped `lime.db` (`renew.rs:240`) **[exists]**.
- **Every retrain and delta keeps the `basescore` scale.** A check before shipping is required.

### The sync file

- It is one small file with only the learned records. **There is no base, delta or snapshot for the sync.**
- Once a day each device reads the whole file, merges it and writes it back.
- It carries **no prebuilt rows and no `basescore`**.
- Rows are matched by `(context, word)`. `userscore` and `customorder` travel.
- A word that the older base of a device does not have is added as a learned word.
- **The user's decisions travel with their time:** removed and added phrases (`ngram.customorder` marks with `phrase_time`) and deleted pairs (`pair_decision(first, second, removed, time)`). Without them a removed word comes back from another device. **The exact list is to be confirmed** (dime).

| Part | Today in the lime-core merge |
|---|---|
| `userscore`, `customorder`, a missing word, no `basescore` copied | **[exists]** (`merge_model`, `merge.rs:153`) |
| `phrase_time` decisions | **[exists]** (`older_decisions`, `merge.rs:234`) |
| `pair_decision` | **[to build]**: the merge does not take it (`merge.rs:969` only reads the target's own) |
| The small file itself and its format version | **[to build]** |

Size, measured with sample words and made-up scores: 5,000 records about 60 KB zipped, 20,000 about 210 KB. The decision records are not in this measurement.

### Versions

- **Different base versions still sync.**
- The sync file has its own format version. An older app that finds a newer format **leaves the file untouched, stops syncing and asks the user to update LIME**. Typing and learning go on. The text is not approved.
- A backup file is different: it holds a database. An older one is upgraded on the private copy with the upgrade that LIME has today, then merged. That is `user_version` 105 with `onUpgrade` (`LimeDB.java:158`, `706`), `upgradeIfNeeded` (`LimeDB.swift:283-365`) and the common upgrade of lime-core (`common.rs` `upgrade`). A new record comes with a normal database upgrade. A backup from a newer database version is refused (`check.rs:16-30`) **[exists]**, the file unchanged.
- **The merge does not upgrade an older backup today** **[to build]**. `merge` in `lime_files.rs` merges its unpacked copy as it is (`:406-416`) and converts the target only (`:422`). Restore does upgrade its copy (`dbserver.rs:760-766`), but `lime_merge_files` has no argument for the shipped database that this needs (`:675-685`).

### Off or limited

- The sync carries no input table. A table installed or imported on one device does not appear on another by sync.
- Each daily run reads and writes the whole file.
- No clear action travels to other devices.
- iPhone: no promised daily run (section 4.1). Without Full Access, words learned in the keyboard stay on the phone.
- 合併 skips the supplied 行列 and 注音 tables of the other file (`merge.rs:348-350`).

### Open, not decided

- **Settings and user-added table words:** do they travel? Proposed yes, both are small.
- **Tables that the user imported.**
- **A new or second device:** how it learns which input methods to download, how that fits "set up like a restore", and how it fits the removal on all devices.

## 1. Today

- The submodule pin is `0b8545a`. The design needs lime-core `393f5ce` or later.
- `LimeCore.merge` and `LimeCore.writePackage` wrap lime-core (`LimeCore.swift`, `LimeCore.java`) **[exists]**. No screen calls a merge.
- 備份 writes a ZIP **without `manifest.json`**. Android takes `databases/lime.db` out of a lime-core package and zips it again (`LimeDB.writeBackup`, `DBServer.backupDatabase`). On the iPhone the keyboard copies its own database and the app zips it (`requestKeyboardBackup`, `TableSyncEngine.processBackupExportRequestIfNeeded`), so it needs a keyboard that answers.
- So **lime-core refuses each present LIME backup** for a merge, also from LIME 7 test apps.

## 2. All three platforms **[to build]**

- 合併 beside 備份 and 還原, with these texts (approved by the owner):

| Place | Text |
|---|---|
| Button | 合併 |
| Card | 合併另一部裝置的備份檔 / 保留目前的資料，並加入備份檔的詞語和學習紀錄 |
| Question | 合併會將備份檔的詞語、學習紀錄和碼表加入目前的個人詞庫。目前的資料和設定會保留。LIME 會先自動備份目前的資料。確定要合併嗎？ |
| Result | 合併完成。 |
| Failure | 無法合併，目前的資料沒有變更。 |

- 備份 and the safety backup are the package of `lime_package_write`, from the app database, with the settings. The sync file is not this package.
- A 同步 page (proposed): off at first, 建立同步檔 and 選擇同步檔 (proposed), 立即同步, 上次同步, the last error, and the privacy text.

- **Before the write of the sync file**, read it again. If it changed since the first read, merge the new one and build the file again. If it keeps changing, stop and try at the next run. This makes the time for two writers short, but it does not close it.
- **A new sync file is built from the old one plus the learned records of the device**, so records that the device does not use stay.
- **Private copy and swap** of the database (sections 3 to 5) are only for LIME. DIME merges inside its live database.

### Backup password **[to build]**

The owner decided: the user can set a ZIP password for backup, restore and sync. It is off by default. The file rules (AES-256 in a standard ZIP, one result for "password needed" and one for "wrong password or damaged file", because the core cannot always tell the two apart) belong to the [shared document](../native/lime-core/docs/DESIGN_MERGE_SYNC.md).

- 備份 can set a password. 還原 and 合併 ask for one only for a protected file.
- Before a password is set, a warning says that a forgotten password cannot be recovered.
- The sync password is entered once on each device. The iPhone and the Mac keep it in the Keychain. On the iPhone only the app can read it, not the keyboard, also in a background run after the first unlock. Android protects it with the Android Keystore.
- The password is never in `lime.db`, in synced settings or in logs.
- A changed password pauses the sync, and the app asks for it again.
- Safety backups have no password.
- The texts are not written and not approved.

## 2.1 Removal and 還原 **[to build]**

### A removed input method

The owner decided this before the sync stopped carrying tables. **How it fits now is [open]** (see above): a removal record is not a learned record.

- A removal **travels to all devices** (desktop exception below). lime-core owns a dated removal record in `lime.db`.
- A record comes only from an explicit removal by the user. **A missing or empty table in a backup is never a removal.**
- A later install or import of the same input method wins over an older removal.
- Before a removal from another device is applied, LIME makes a safety backup. If it cannot, it does not apply the removal and shows why.
- To undo, the user restores that backup. Proposed: this restore counts as a new install with its own date, so the method stays and returns to the other devices when their sync runs.
- **Phone:** the method leaves the list and the keyboard. After the run, the app says which method was removed because of another device, and offers the backup. The texts are not written yet.
- **Desktop exception:** 大易, 行列, 注音 and 倉頡 have their own places on the desktop. When a LIME device removes one of them, **it stays in DIME**, and LIME for macOS does the same. Each other table, such as 輕鬆, is removed there too. The phones remove each method.
- **A removal on the Mac itself** of one of these four works on that Mac and travels to the phones. Other desktops keep the method.
- **Mac:** a removed method leaves 自建, or its own place if the user removed it on this Mac. The running input method shows the same message one time.
- **The active method is removed:** the keyboard changes to the first enabled method, as `syncIMActivatedState` (iPhone) and `ensureActiveIMInActivatedList` (Android) do today. With none left, the iPhone types English only **[exists]**; Android and macOS **[not tested]**. The message names the new active method.
- **Supplied table removed on this Mac:** a newer seed or a start of LIME must not bring it back. The name stays in `removed_tables`, which the upgrade of lime-core reads today **[exists]**; the Mac app must also not copy the rows from its own seed. Only an install by the user ends this.
- DIME and the Mac keep the record unchanged, also where they keep the table. How DIME handles the tables of these four is **[open]** on the DIME side.

### 還原

- 還原, also 還原預設資料庫, **pauses the daily sync** on this device until the user turns it on again. The page says that it is paused and why.
- A restore removes nothing on other devices.

### Existing clear actions

They stay unchanged **[exists]**, and no clear travels to other devices.

- 還原預設資料庫 (Android and iPhone) pauses the sync like 還原.
- 清除關聯字庫 (iPhone, page of 關聯字庫) acts on one device, so the next sync can bring those phrases back.

### Safety backups

Today LIME keeps **none**, on Android and on the iPhone: a restore renames the new file over the live one (`LimeDB.restoreFrom`, `LimeDatabaseFile.replace`; `DBServer.replaceLiveDatabase`). The iPhone keeps only a copy of a damaged file.

There are two separate sets, so that the daily sync never pushes out a backup from the user's own action:

| Set | Made before | Proposed number |
|---|---|---|
| User | 還原 and 合併 | 3 |
| Sync | A sync run that changes the database | 3 |

A sync backup from before a removal is kept until three newer removals came, not until three newer runs.

The daily run can also upgrade input tables before the sync: see `LIME_TABLE_UPDATE.md`.

## 2.2 Settings **[open]**

Whether settings travel is not decided (proposed yes). If they do, the earlier rules apply: phone to phone (LIME on Android and iPhone) and desktop to desktop (DIME and LIME for macOS), the later change wins for each setting, the other group passes through unchanged, and a manual 合併 keeps the present settings. No platform keeps a change time for a setting today.

## New device **[to build]**

The earlier decision: a user with a new device picks the sync file, and the device is set up like a restore. The sync file now holds learned records only. So the device downloads its input tables from GitHub. How it learns which ones is **[open]**, and so is how this fits "like a restore".

1. Pick the sync file (選擇同步檔, proposed). Enter the password if it has one.
2. Read and check the whole file in a private folder. **If this fails, nothing is written**, and the sync stays off.
3. Make the safety backup, and merge. An empty device and a device with data use this same step.
4. Turn the daily sync on. This is not 還原, so nothing is paused.

The language model comes with the app. If settings travel, the file wins at the first join for each setting that it has, and the other settings stay. The new action is offered first in the first setup, before the other steps, and is also on the 同步 page.

- **Android:** the 設定 tab has the steps to enable and select LIME and, with no method, 尚未安裝任何輸入法 and 安裝輸入法 (`SetupFragment`) **[exists]**.
- **iPhone:** the 設定 tab shows the steps for 允許完整取用 and the same two texts (`SetupTabView`) **[exists]**. The app merges into cold (section 4.2). Use the merge, not the restore path: a restore gives a new epoch, and the keyboard would lose words that it has not sent.
- **macOS:** there is no first setup today. Proposed: after the first start, the 設定 window opens one time and offers the sync file first.

## 3. Android **[to build]**

- One database, one app process. One WorkManager job each day, a run when the app opens, and 立即同步. Android can delay the job (battery saver, a force stop stops it until the next open).
- The sync file is a document from the system picker, with a persisted read and write permission.
- Merge: copy the live file with the SQLite of lime-core only, merge the copy, and swap it under `FILE_LOCK` of `LimeDB`. The swap is like `restoreFrom`, but without `lime_learning_restored`.
- **Learning during a merge:** from the copy to the swap, the keyboard reads the live file and keeps all its writes (learned batches and score changes) in memory. It writes them after the swap. A batch stays valid after a merge. **If Android ends the process in this time, those uses are lost.**
- The safety backup comes first.
- After the swap: clear the caches. A new table from 合併 appears, as `buildActivatedIMList` in `LIMEService` reads `im`.

## 4. iPhone

The keyboard has its database (hot), the app has its database (cold). The exchange between them stays. Only cold and the sync file are part of the sync.

### 4.1 Triggers

| | With Full Access | Without Full Access |
|---|---|---|
| Keyboard closes | Sends its learning to cold (`flushPendingLearning`, `lime_learn_transfer`) **[exists]**. If the last sync is older than one day, asks iOS for a background run **[to build]**. | Nothing leaves the keyboard |
| Who can ask for a run | Keyboard and app | Only the app |
| Words learned in the keyboard | Reach the sync file | **Do not leave the keyboard** |
| Merged words from other devices | Arrive when the keyboard opens (`lime_learn_take`) **[exists]** | Arrive too **[exists]** |

`BGTaskScheduler` accepts a request from a keyboard with open access; Apple's page for `BGTaskScheduler.Error.Code.unavailable` names a missing open access as a reason for the error. Only the app is launched **[not tested]**. The app asks for its next run in each run. The app can never read the keyboard database.

iOS gives **no guarantee of a daily run**. A force quit of the app, Background App Refresh off, Low Power Mode and rare use reduce the runs. LIME promises no interval before a one-week trial on a real iPhone.

The background identifiers and modes are not in the `Info.plist` files today **[to build]**.

### 4.2 The merge into cold **[to build]**

1. Make the safety backup. Take `keyboard.flush.lock` (`KeyboardFlushLock`) and hold the database of the app (`DBServer.alone`).
2. Copy cold, merge the copy, check it.
3. Swap it in with the existing `replaceLiveDatabase` and `isOtherData: false`. Do not use `installRestoredDatabase`: it gives a new epoch, and the keyboard would replace its database as after a restore.
4. Release the lock, then publish (`ColdPublisher`).

The keyboard asks for the lock without a wait. While the app holds it, the keyboard sends nothing, and its waiting words stay in hot. It sends them after the next close, into the new file. So words that it learns during a merge are in the result. In the app, edits wait.

The background run must cancel the merge (the progress callback) and release the lock when iOS says that the time ends. iOS can stop an app that is suspended with a lock in the shared folder **[not tested]**.

The restore path sets complete file protection on its files. A run on a locked iPhone cannot read such a file. The sync files need a protection that allows a background run **[not tested]**.

### 4.3 What the keyboard must get **[to build]**

- Learned words and phrases: `lime_learn_take` **[exists]**, without Full Access too.
- Removed words and pairs: the keyboard must get the decisions **[not checked]**.
- Tables, from 合併 of a backup only: mark each table from the merge report as replaced (`DBServer.markTableReplaced`), keep its waiting row learning (today only for `related`, `TableSyncEngine.applyFencedTable`), publish `im.json` and call `syncIMActivatedState`.

## 5. macOS **[to build]**

This repository has no LIME for macOS yet. lime-core has the C functions ([DESIGN_MACOS_DESKTOP.md](../native/lime-core/docs/DESIGN_MACOS_DESKTOP.md)).

- One database, no hot and cold. A timer in the running input method does the daily run. If the input method does not run, no sync runs.
- Learning during a merge: as on Android.
- Rows that 合併 adds to a table go **after the present rows of the same code**, so that no candidate moves. The desktop order is `basescore` and then `_id` ([DESIGN_MACOS_DESKTOP.md](../native/lime-core/docs/DESIGN_MACOS_DESKTOP.md)), and an added row keeps its `basescore`, so this needs work in lime-core **[to build]**. The phones follow the rule in the shared document.
- 行列, 倉頡, 注音 and 大易 have their own places and use the tables of macOS. A removal from another device does not remove them (section 2.1). Each other table is used through 自建 (decided). A table keeps its own name in `lime.db`, and 自建 must be able to read it. With several such tables, how the user picks one is **[open]**.

## 6. Storage services

Picking and reading a file from iCloud Drive, OneDrive or Google Drive is what 還原 uses today. A write to the same picked file later, and in the background, is **[not tested]** for each service on Android and iPhone. A service that fails here does not work for the daily sync, and the page must show the error.

## 7. App Review

Rule 4.4.1 says that a keyboard must "collect user activity only to enhance the functionality of the user's keyboard extension on the iOS device", and must work without Full Access. The design: the sync is off by default, the user turns it on, the data goes only to the user's own storage, and the keyboard works without it. Apple can still see the sync as a use outside this rule. This is a risk until a review.

## 8. Platform tests

In addition to the shared tests:

| Platform | Test |
|---|---|
| iPhone | Type during a merge in cold. Stop the app in each step. Locked phone. Full Access off, then on. Force quit and Background App Refresh off. One week of daily use, with the times of the runs. |
| iPhone | A table that 合併 adds appears in the keyboard, and waiting row learning stays. |
| Android | Type during a merge. Stop the process during a merge. Battery saver. Permission of the file after a restart. |
| macOS | Input method not running for days. A table that 自建 reads. |
| Each | Each storage service: write the same file, in the background, and offline. |
| Pairs | Android and iPhone, Android and macOS, iPhone and macOS, each with DIME |

Sync file and versions:

| Test | Expected |
|---|---|
| Look in the sync file | Learned records and decisions only: no table, prebuilt row or `basescore` |
| Two devices with different base versions | Both sync; a word absent from the older base is added as a learned word |
| Remove a word or delete a pair on A, sync A and B twice | It does not come back |
| A file with a newer format | The file is unchanged, the sync stops, the app asks for an update; typing and learning go on |
| Upgrade the base or apply a delta | Learned data stays |
| A retrain or delta before shipping | The `basescore` scale check passes |
| An older backup, then 合併 | Upgraded on the copy, then merged |
| A backup from a newer database | Refused, the file unchanged |
| The sync file changes between read and write | Both changes are in the result |

Removal and restore (the tests with other devices wait for the open point on removal):

| Test | Expected |
|---|---|
| Remove 輕鬆 on a phone, sync all | Gone on all, also DIME and Mac; each made a safety backup first |
| Remove 大易, 行列, 注音 or 倉頡 on a phone, sync all | Gone on the phones; stays in DIME and on the Mac |
| Remove one of these four on the Mac | Gone on that Mac and on the phones; stays on other desktops |
| Remove on A, install or import later on B | It stays, on all |
| A backup with a missing or empty table | No removal |
| Remove the active method | Another one is active, with the message |
| Remove one of these four on the Mac itself, then a newer seed and a restart | Stays removed on that Mac |
| Undo from the safety backup, sync on again | The method is on all devices |
| 還原, then wait a day | No sync until the user turns it on |
| Many daily runs after 還原 | The user's backups are all there |

Backup password:

| Test | Expected |
|---|---|
| 備份 with a password, then 還原 and 合併 on each platform | Each asks for it; the data is complete |
| A file without a password | No question |
| No password; a wrong one; a damaged file | "password needed"; "wrong password or damaged file" for the other two; no data changes |
| Sync on a second device | Asks once, then runs without a question |
| Background run on a locked iPhone, after the first unlock | The app reads the password and the sync runs |
| The same before the first unlock after a restart | No run, no data change; a later run works |
| The password changes on one device | The others pause and ask |
| Look in `lime.db`, synced settings, logs and safety backups | No password; safety backups open without one |

New device:

| Test | Expected |
|---|---|
| New Android, iPhone, macOS and Windows device from the same sync file | Learned words, phrases and decisions arrive; typing works |
| File that cannot be read, wrong password, or a stop during the read | Nothing changes on the device or in the file; sync stays off |
| Empty device joins, then compare the file before and after | Nothing is removed or weaker |
| Device with its own learned words joins | Nothing is lost; both sides have the union |
| iPhone joins with Full Access off, then on | The keyboard has the words both times; words learned before are kept |
