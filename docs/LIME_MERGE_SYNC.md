# Merge and sync in LIME (Android, iPhone, macOS)

The shared design is in [DESIGN_MERGE_SYNC.md](../native/lime-core/docs/DESIGN_MERGE_SYNC.md). This page has only what LIME does. The link works after the submodule `native/lime-core` moves to a commit that has that document.

Marks: **[exists]**, **[to build]**, **[not tested]**, **[open]**.

The owner decided that a removed input method is removed on all devices, with one exception for 大易, 行列, 注音 and 倉頡 on the desktop (section 2.1), and that the sync also carries the settings (section 2.2). Where the shared document says something else, these decisions count.

## The basic idea

**[owner]** The base of the sync is the `lime.db` that is shipped with the installed app, never GitHub. **The bridge is the delta to it:** everything that the user has beyond the shipped `lime.db` (installed input tables, own rows and removals, learned words, phrases, settings). A table that the user downloaded is beyond the shipped `lime.db`, so it is in the bridge.

The shipped files differ: phones have no input tables in them, LIME for macOS and DIME have some. For a table that the device's own shipped `lime.db` has and another device lacks:

| Table | What the device writes |
|---|---|
| 行列 and 注音, also the supplied ones | The whole table with its `im` rows. A device that lacks it takes it (**[to build]**: the merge skips supplied ones) |
| 倉頡 and each other table | The whole table with its `im` rows |
| 大易 of LIME (the Mac has it supplied) | The whole table; it syncs between LIME devices |
| 大易 of Windows | Never |

So the delta is exact for the language model and the learning: `lime_package_write` leaves out the supplied rows of the model (`lime_files.rs:555-556`) **[exists]**. Input tables are written whole. Today no record tells the user's rows in them from supplied rows.

### Different app versions

Two devices can have different app versions, and so different shipped `lime.db` files. **The learning is stored by text, not by row number:**

- The key of the model is `(context, word)` (`common.rs:447-448`).
- A merge of learned values matches the same two texts (`merge.rs:161-164`, `173-177`), and table rows match by `code` and `word` (`merge.rs:623`).
- All merge rules use names, codes and words, never `_id`. The one exception is the number of supplied `related` rows of the DIME seed (`merge.rs:1-4`).

So a learned word goes onto the model that the receiving device has, whatever its version. The limit is a newer database version, below. Line numbers are of lime-core `393f5ce`. A sync between two app versions is **[not tested]**.

### Older and newer database versions

**Owner:** LIME uses the database upgrade that it has today. No other one is designed. It is `PRAGMA user_version` 105 with `onUpgrade` on Android (`LimeDB.java:158`, `706`), `upgradeIfNeeded` on the iPhone (`LimeDB.swift:283-365`), and the common schema upgrade of lime-core (`common.rs` `upgrade`; `ngram_schema` and the common schema number in `metadata`) **[exists]**.

- **Older bridge or backup:** it is upgraded on the private copy with this upgrade, then merged **[to build]**.
- **A new record**, such as the one for the rows of the user, comes with a normal database upgrade **[to build]**.
- **Newer version:** the app cannot upgrade it. lime-core refuses it (`check.rs:16-30`) **[exists]**. The file stays unchanged, typing and learning go on, and the page says that LIME needs an update **[to build]**. The text is not approved.

**What the merge does today:** `lime_merge_files` does not upgrade an older source, and does not refuse it. `merge` in `lime_files.rs` unpacks a private copy, refuses only a newer one (`:392`, `:412`, `:450`), and merges from that copy without an upgrade (`:406-416`). `converter::convert` runs on the target only (`:422`). The merge takes the columns that both databases have (`merge.rs:130-134`). Restore does upgrade its copy (`dbserver.rs:760-766`, `upgrade_private`). That function needs the shipped database, and `lime_merge_files` has no argument for it (`lime_files.rs:675-685`). It adds only the common tables; the steps of `onUpgrade` and `upgradeIfNeeded` are in the apps.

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

- 備份, the safety backup and the bridge file are the package of `lime_package_write`, from the app database, with the settings.
- A 同步 page (proposed): off at first, 建立同步檔 and 選擇同步檔 (proposed), 立即同步, 上次同步, the last error, and the privacy text.

- **Before the write of the bridge**, read the bridge file again. If it changed since the download, merge the new one and build the package again. If it keeps changing, stop and try at the next run. This makes the time for two writers short, but it does not close it.
- **Private copy and swap** of the database (sections 3 to 5) are only for LIME. DIME merges inside its live database.
- **大易:** the 大易 of LIME is in the bridge and syncs between LIME devices, with the codes that the user added. The 大易 of Windows never enters the bridge. DIME does not take the 大易 of LIME. It passes that table through unchanged, so a Windows run never removes it from the bridge **[to build]**.
- `lime_package_write` leaves out the supplied rows of the language model and keeps the 行列 and 注音 tables, also the supplied ones (`copy_of_user` in `lime_files.rs`; `remove_supplied` in `common.rs` runs only for a DIME backup on Windows) **[exists]**. The merge still skips supplied 行列 and 注音 tables (shared document).

### The daily run: check before a download **[to build]**

The owner asks that a device does not download and unzip the bridge each day when nothing changed.

1. Read only the date, the size and, where the service gives one, the version of the file, **without a download**. If they are the same as after our last complete run, and the change counter in `lime.db` is the same, **stop**.
2. Else get the file and read only its **sync ID**, without unpacking the rest. If the ID is the one of our last complete run, the bridge has nothing new: stop, or write only our changes.
3. Else unpack and merge.

| Device | Read in step 1 |
|---|---|
| iPhone | Resource values of the picked file; `NSMetadata` items for iCloud Drive |
| Android | `COLUMN_LAST_MODIFIED` and `COLUMN_SIZE` of the document |
| macOS | Attributes of the file, without waking a file that is only in the cloud |

- If a service gives no usable date, go to step 2.
- **At least once in seven days the run does the full merge** (proposed by dime), whatever step 1 and 2 say.
- **Remember the date and size also after our own write.** Else each device downloads its own file the next day. A run that fails remembers nothing.
- The change counter and the sync ID do not exist today. Each write of the bridge gives it a new ID.
- With a password, step 2 needs the password to read the ID **[open for lime-core]**.

What each service reports, and if a read of it starts a download, is **[not tested]**:

| Service | iPhone | Android | macOS |
|---|---|---|---|
| iCloud Drive | [not tested] | — | [not tested] |
| OneDrive | [not tested] | [not tested] | [not tested] |
| Google Drive | [not tested] | [not tested] | [not tested] |
| Local folder | [not tested] | [not tested] | [not tested] |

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

- A removal **travels to all devices** (desktop exception below). lime-core owns a dated removal record in `lime.db`.
- A record comes only from an explicit removal by the user. **A missing or empty table in a package is never a removal.**
- A later install or import of the same input method wins over an older removal.
- Before a removal from another device is applied, LIME makes a safety backup. If it cannot, it does not apply the removal and shows why.
- To undo, the user restores that backup. Proposed: this restore counts as a new install with its own date, so the method stays and returns to the other devices when their sync runs.
- **Phone:** the method leaves the list and the keyboard. After the run, the app says which method was removed because of another device, and offers the backup. The texts are not written yet.
- **Desktop exception:** 大易, 行列, 注音 and 倉頡 have their own places on the desktop. When a LIME device removes one of them, **it stays in DIME**, and LIME for macOS does the same. Each other table, such as 輕鬆, is removed there too. The phones remove each method.
- **A removal on the Mac itself** of one of these four works on that Mac and travels to the phones. Other desktops keep the method.
- **Mac:** a removed method leaves 自建, or its own place if the user removed it on this Mac. The running input method shows the same message one time.
- **The active method is removed:** the keyboard changes to the first enabled method, as `syncIMActivatedState` (iPhone) and `ensureActiveIMInActivatedList` (Android) do today. With none left, the iPhone types English only **[exists]**; Android and macOS **[not tested]**. The message names the new active method.
- **Supplied table removed on this Mac:** a newer seed or a start of LIME must not bring it back. The name stays in `removed_tables`, which the upgrade of lime-core reads today **[exists]**; the Mac app must also not copy the rows from its own seed. Only an install by the user ends this.
- The record travels through DIME and the Mac unchanged, also where they keep the table. How DIME merges the tables of these four is **[open]** on the DIME side.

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

The daily run can also upgrade input tables before the sync: see `LIME_TABLE_UPDATE.md` on branch `jrywu/docs-table-update`.

## 2.2 Settings **[to build]**

The owner decided that the sync also carries the settings, as Settings Sync of VS Code does, but only phone to phone (LIME on Android and iPhone) and desktop to desktop (DIME and LIME for macOS). The later change wins for each single setting. The other group passes through unchanged. A manual 合併 keeps the present settings.

The rules are in the [shared document](../native/lime-core/docs/DESIGN_MERGE_SYNC.md). Where it still says that the sync carries no settings, this decision counts. No platform keeps a change time for a setting today.

## New device **[to build]**

The owner decided: a user with a new device picks the bridge file, and the device is set up from it, like a restore. It is the same action as joining the sync (選擇同步檔, proposed). No separate backup file is needed.

### The action

1. Pick the bridge file. Enter the password if it has one.
2. Read and check the whole file in a private folder. **If this fails, nothing is written**, to the device or to the file, and the sync stays off.
3. Make the safety backup, and merge. An empty device and a device with data use this same step, so the user never chooses between restore and merge.
4. Turn the daily sync on. This is not 還原, so nothing is paused.

The device gets each input table that it can use, learned words, phrases, removal records and the settings of its own group. The language model comes with the app.

- **Settings at the first join:** the bridge wins for every setting that it has, also on a device that already has LIME. Settings that the bridge lacks stay on the device and are added to it. Later runs use the change times.
- **大易:** the 大易 of Windows never enters the bridge. So a new phone gets 大易 only from a LIME device that has it. Else the user downloads it as today.
- **The new bridge is always built from the old bridge plus the data of the device.** So records that the device does not know, and the settings of the other group, stay.

### What lime-core must still do

| Needed | Today |
|---|---|
| Take the supplied 注音 and 行列 tables, their `im` rows and the user's rows when the target lacks them | The merge skips them |
| Take the removal records, so that a removed method does not come back | The merge does not read `removed_tables` |
| Read and write the settings | A merge reads no settings |
| Build the new bridge from the old bridge plus the data of the device | `lime_package_write` writes only the database of this device **[exists]**. What the device does not take (other desktop tables, layouts, unknown records, the other settings group) must stay. |

Until the last row is built, no device may write the bridge: it could remove data that nobody removed.

### Enabled methods and keyboards

The on or off state and the keyboard of each method are `im` rows. A table that is empty on the device, as on a new phone, takes them with its rows **[exists]**. So the user does not install or enable methods again. If a row names no keyboard, or one that this device does not have, LIME sets the normal keyboard of the table **[to build]**. The current method is not synced, so the first enabled one is used.

### Android

- **Today:** the 設定 tab has the steps to enable and select LIME and, with no method, 尚未安裝任何輸入法 and 安裝輸入法 (`SetupFragment`).
- **First setup:** the new action is offered first, before the other steps. The same action is on the 同步 page.
- After the merge and swap (section 3), the app writes the settings to the default `SharedPreferences`, and the keyboard reads `im` again. The user still enables and selects LIME in the system.

### iPhone

- **Today:** the 設定 tab shows the steps for 允許完整取用 and, with no method, 尚未安裝任何輸入法 and 安裝輸入法 (`SetupTabView`). The supplied `lime.db` has empty input tables.
- **First setup:** the new action is offered first, before the other steps. The same action is on the 同步 page.
- **App:** merges into cold (section 4.2), writes the settings to the App Group, and publishes. Use the merge, not the restore path: a restore gives a new epoch, and the keyboard would replace its database and lose words that it has not sent.

| At the next open of the keyboard | Full Access on and off | State |
|---|---|---|
| Tables | Copied from the published cold | The copy exists for changed tables **[exists]**; marking each table of a merge is **[to build]** |
| Learned words and phrases | `lime_learn_take` | **[exists]** |
| Enabled methods and keyboards | Read from `im.json` | **[exists]** |
| Settings | Read from the App Group | **[exists]** for most |
| 漢字轉換, 字根反查 | The keyboard has its own values; the app must send them (`PrefInbox`, as after a restore) | **[to build]** for sync |

Without Full Access all of these still arrive, by the code **[not tested]**. Words that the keyboard learns stay on the phone. Without Full Access the app cannot see them, and a later merge must keep them in the tables that it replaces **[to build]**.

### macOS

- **Today** (working copy of LIME for macOS, not in this repository): there is no first setup. `Install.command` installs, the user adds LIME in System Settings, and the first start copies the supplied `lime.db`. The only window is 設定.
- **First setup:** proposed: after the first start, the 設定 window opens one time and offers the bridge file first. The same window has the 同步 part.
- 行列, 倉頡, 注音 and 大易 are in their own places. Their supplied rows stay, and the user's rows of the bridge are added **[to build]**. Other tables are used through 自建 **[to build]**. The desktop settings go to `UserDefaults`. The input menu keeps its own choice of method.

## 3. Android **[to build]**

- One database, one app process. One WorkManager job each day, a run when the app opens, and 立即同步. Android can delay the job (battery saver, a force stop stops it until the next open).
- The bridge is a document from the system picker, with a persisted read and write permission.
- Merge: copy the live file with the SQLite of lime-core only, merge the copy, and swap it under `FILE_LOCK` of `LimeDB`. The swap is like `restoreFrom`, but without `lime_learning_restored`.
- **Learning during a merge:** from the copy to the swap, the keyboard reads the live file and keeps all its writes (learned batches and score changes) in memory. It writes them after the swap. A batch stays valid after a merge. **If Android ends the process in this time, those uses are lost.**
- The safety backup comes first.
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

1. Make the safety backup. Take `keyboard.flush.lock` (`KeyboardFlushLock`) and hold the database of the app (`DBServer.alone`).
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
- Rows that a merge adds to a table go **after the present rows of the same code**, so that no candidate moves. The desktop order is `basescore` and then `_id` ([DESIGN_MACOS_DESKTOP.md](../native/lime-core/docs/DESIGN_MACOS_DESKTOP.md)), and an added row keeps its `basescore`, so this needs work in lime-core **[to build]**. The phones follow the rule in the shared document.
- 行列, 倉頡, 注音 and 大易 have their own places and use the tables of macOS. A removal from another device does not remove them (section 2.1). Each other table is used through 自建 (decided). The synced table keeps its own name in `lime.db`; 自建 must be able to read it. With several such tables, how the user picks one is **[open]**.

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
| Versions | A bridge and a backup of an older version: upgraded on the copy, then merged. A newer one: refused, the file unchanged, typing and learning go on |

Removal and restore:

| Test | Expected |
|---|---|
| Remove 輕鬆 on a phone, sync all | Gone on all, also DIME and Mac; each made a safety backup first |
| Remove 大易, 行列, 注音 or 倉頡 on a phone, sync all | Gone on the phones; stays in DIME and on the Mac |
| Remove one of these four on the Mac | Gone on that Mac and on the phones; stays on other desktops |
| Remove on A, install or import later on B | It stays, on all |
| A package with a missing or empty table | No removal |
| Remove the active method | Another one is active, with the message |
| Remove one of these four on the Mac itself, then a newer seed and a restart | Stays removed on that Mac |
| Undo from the safety backup, sync on again | The method is on all devices |
| 還原, then wait a day | No sync until the user turns it on |
| Many daily runs after 還原 | The user's backups are all there |
| The bridge changes between download and write | Both changes are in the result |
| Daily run, nothing changed here or in the bridge | No download |
| Another device wrote the bridge | Downloaded and merged |
| Date or size changed, same sync ID | Nothing is unpacked; only our changes are written |
| The run after our own write | No download |
| A service without a usable date | The sync ID decides |
| Same date and size, but other content, for seven days | The full merge finds it |
| A failed run, then the next one | It does the work again |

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
| New Android, iPhone, macOS and Windows device, each from a bridge made by each other kind | Usable tables, learned words, phrases, removals and the settings of its group arrive; typing works at once |
| Bridge made only by the other group | Data arrives; the settings of the device stay and are added |
| First join with changed settings on the device | The bridge wins where it has the setting; the others stay and are added |
| New phone, bridge with Windows devices only, then with a LIME device that has 大易 | No 大易, the download works; then 大易 arrives |
| A bridge with unknown records and the other settings group, then a write | Both are still there |
| A Windows run on a bridge with the 大易 of LIME | DIME keeps its own 大易; the table in the bridge is unchanged |
| Phone without 注音 and 行列 joins | It gets both |
| The same with a password | Asked once; then the same result |
| File that cannot be read, wrong password, or a stop during the read | Nothing changes on the device or in the file; sync stays off |
| Empty device joins, then compare the bridge data before and after | Nothing is removed or weaker, also data that this device cannot use |
| Device with its own tables and learned words joins | Nothing is lost; both sides have the union |
| iPhone joins with Full Access off, then on | Keyboard has tables, settings and words both times; words learned before are kept |
