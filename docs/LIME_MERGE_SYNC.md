# Daily sync, backup and restore in LIME 7 (Android, iPhone, iPad, macOS)

LIME 7 and DIME 2 share one engine (lime-core), one database format and one live `lime.db` on each device. The input tables, the language model and the learning are all in it. The sync carries rows of `lime.db` between devices, and an imported table as a `.limedb` file. It adds no second live database and no schema for one platform.

The database rules belong to the shared design, [DESIGN_MERGE_SYNC.md](../native/lime-core/docs/DESIGN_MERGE_SYNC.md) in lime-core. DIME 2 has its own page for Windows. This page has the design as the owner decided it, and the LIME parts.

**Marks.** **Decided**: the owner said it or confirmed it. **Proposed**: a technical choice, not a decision of the owner. **Code**: a fact read in the source of `lime7` at `70645726a`.

**State: design only.** Nothing of the daily sync is built or tested.

**History.** January 1, 2027: the daily sync with bridge databases replaces two older designs of December 28, 2026: one small shared ZIP file, and immutable snapshots under unique names.

## 1. Goals

- **Decided:** what the user taught LIME or DIME reaches all of the user's devices, about once a day.
- **Decided:** there is no server of ours. The user's own cloud storage carries files.
- **Decided:** a clash of files must not lose learned words. It may delay them by a run.
- **Decided:** the sync is off until the user turns it on. Typing and learning work the same with and without it.

### What the sync carries

| Data | In the sync | Mark |
|---|---|---|
| Learned words and phrases, their counts and their order | Yes | **Decided** |
| Removed words, phrases and pairs | Yes | **Decided** |
| A removed input method | Yes, it is removed on all devices. On Windows the four methods that come with DIME 2 stay | **Decided** |
| The language model | No. It comes with the app | **Decided** |
| Supplied tables | Only a note with name and version. The table is downloaded from GitHub | **Decided** |
| The 大易 of Windows | The supplied table: no. Words that the user added to it by hand (DIME 自建詞庫) sync, also from Windows, only the added words. Its pick counts (`@#dayi/`) and keyed words (`#d/`, `#e/`) are still open, and DIME does not send them until this is decided. The 大易 of LIME syncs between LIME devices | **Decided**, except the open point |
| Settings | Yes, phone to phone and desktop to desktop, each setting by itself | **Decided** |
| Tables that the user imported | Yes. The table is a `.limedb` file in the folder `tables`. A note about it goes through bridge, merge, `outbound.db` and `main.db` | **Decided** |
| The upgrade of a table to a newer version | No. The user does it on each device with 更新 | **Decided** |
| Words that the user added to a table by hand, in DIME 2 the 自建詞庫 | Yes, as learned words: bridge, merge, `outbound.db` and `main.db`. Also those of the 大易 of Windows, whose supplied table stays out | **Decided** |
| Recent emoji, scores of English words | Yes, as rows of the same databases, with no file of their own | **Decided** |

## 2. The files

Cloud storage works on whole files. Each device downloads a file from the service, works on its local copy and uploads the result. A file lock on one device is not visible on another. So the design does not depend on locks.

| File | Writer | Readers | Content |
|---|---|---|---|
| `bridge-<id>.db` | That device only | The merge runner | The latest state of every word that this device taught, its rows of user tables, its settings, recent emoji and English scores, a note for each table that it imported, and the version it has applied |
| `outbound.db` | The merge runner only | All devices, read-only | The changes of all devices since the running base (outbound delta) |
| `main.db` | The merge runner only | The merge runner, and a new or long-absent device | All merged records, among them the rows of user tables, the settings, recent emoji and English scores, and the notes of the installed tables. No full table and no language model |
| `tables/<name>.limedb` | The device that imported the table | All devices, read-only | One imported table |
| claim | The merge runner | All devices | Who is merging |

- **Decided:** the databases are plain SQLite with fixed names. The current files need no version in the name and no day code.
- **Decided (January 1, 2027):** versions decide, not dates. A date can be wrong, and an old file that arrives late has a new date.
- **Proposed:** `<id>` is a random device ID. The name of the device is inside the database.

### A bridge is not cleaned up

A bridge has one row for each word, phrase or pair that its device taught or removed, with the latest state. A word used 1,000 times is one row. The file grows with the vocabulary of the user, not with each use.

So `main.db` and `outbound.db` can be built again from the bridges at any time. This replaces the earlier rule that a device removes a row after all others have it. That rule could lose words: an old `main.db` that arrived months late could replace the new one when no bridge had the rows any more.

### `main.db` is not a full `lime.db`

**Decided by the owner (January 1, 2027):** `main.db` has the learned records, the removals and, for each installed table, a note with its name, version and source. It has no full table. It also carries what else this page syncs inside the databases: the settings, the recent emoji, the English scores and the rows that the user added, edited or removed in a table.

**The language model is not in it either (decided).** It comes with the app. In `lime.db` the learning is in the same table `ngram` as the model, so only the rows that the user taught, changed or removed go into the sync files. Each of these rows is complete: the word or pair, its code and its count. So it can be applied on a device that has another version of the language model, or whose model does not have the word. If the user used a pair of the model, only that pair goes in.

A new device reads the notes and gets each table from its source:

| Table | Source |
|---|---|
| Supplied by LIME | GitHub. It gets the version that GitHub has now, which can be newer than the one in the note |
| Imported by the user | The folder `tables` in the cloud folder |

Then it applies the learned records. A table that cannot be downloaded yet does not stop the others, and the device tries again in the next run.

### Imported tables

**Decided by the owner (January 1, 2027):** a table that the user imported, for example 自建, syncs as a file of its own, as the tables of LIME on GitHub. It cannot be downloaded from anywhere else, so a device without it would need an import by hand.

| Part | Way |
|---|---|
| The table | One `.limedb` in the folder `tables`. The sync of the device that imported the table makes it from the table in `lime.db`, once for each import |
| The note: name, version, check sum, there or removed | Bridge, merge, `outbound.db` and `main.db`, as a word. An import and a removal are decisions in the sense of section 4 |

- A device that reads a note of a table that it does not have downloads the file, checks it against the check sum and installs it, as a table from GitHub. If the file is not there yet, it tries again in the next run.
- **Order (decided: the sync makes the file):** in its next run after an import, the device makes the `.limedb`, uploads it, and then writes the note into its bridge. So a note normally has its file already.
- This is the same on every platform, also in DIME 2. lime-core must be able to write and read a `.limedb`, which it cannot do today, so that there is one common way.
- A removal removes the table on every device.
- There is no list file in the folder, because it would have many writers. The notes are the list.
- **User tables (decided):** every table without a valid version code, except the 大易 of Windows (section 2), is a user table and syncs in this way, not only a table from before LIME 7 that the user changed (`LIME_TABLE_UPDATE.md`, section 5). **Proposed:** for a table from before LIME 7 this is no decision of the user, so it never replaces the table of another device.
- **Later changes (decided):** the file of a table is uploaded once. A word that is added, edited or removed afterwards goes as a row, as in the next part. Only a new import makes a new file.
- **Proposed:** each import has its own file name, so two devices never replace the file of each other. If two devices have different tables in the same place, the later decision wins, and the file of the other one stays, so no table is lost.
- Learned words of the table sync as all other words.
- **DIME 2 (decided):** a `.cin` that the user imports goes into the table of that input method in `lime.db`, and DIME types from there. The `.cin` stays as fallback, as for the built-in tables. Today DIME reads an imported `.cin` from the file, so this must be built before its tables can sync.

**The upgrade is not part of the sync (decided).** LIME keeps the mechanism of its own tables: it compares the version, shows 更新, and the user starts the update on each device. The rows, the picks and the settings of the user stay. A newer import of an own table is offered with the same button. The sync never changes the version of an installed table by itself.

### Words that the user added by hand

**Decided by the owner (January 1, 2027):** a word that the user adds to a table, with its code, syncs as a learned word. It needs no file of its own.

- To add and to remove such a word are decisions in the sense of section 4. A removal on one device removes the word on all devices.
- The row names its table. If a device does not have that table, it keeps the row and uses it when the table is installed.
- An upgrade of the table keeps these words.
- **Marks (decided):** each table has a user version on top of its base version, and it goes up by one when the user changes a record. `basescore` says whose row it is: above 0 is the table, 0 or empty is the user, below 0 is removed by the user. The new column `userversion` says at which user version the row changed on this device. **Code:** today nothing marks such a row, so this must be built first. It is described in `LIME_TABLE_UPDATE.md`, section 6. Current code does not follow the `basescore` rule yet and must change: the Windows 大易 build writes `basescore` 0 for supplied rows, and `cj` uses -1 rows for later additions.
- **Same way as the language model (decided):** `ngram` gets the same column. A device sends the rows with a `userversion` above that of its last upload. So it does not compare all rows, and the base stays out. A new device gets the base from GitHub or from the folder `tables`, and then these rows on top.
- A row that comes from another device has no `userversion` here, so it is not sent back.
- If the user imports a file over a supplied table, it is no supplied table any more and syncs as an imported table.
- The user version counts on one device only, so the sync does not compare it between devices. Section 4 decides.
- DIME 2 keeps the 自建詞庫 in files. They must also go into `lime.db`, with the files as fallback, before they can sync.

### Settings

**Decided by the owner (December 28, 2026, confirmed January 1, 2027):** phones share their settings with phones, and computers with computers. A change on a phone never changes a computer.

- Each setting is a row of its own, with its group, its name and its value. It goes through bridge, merge, `outbound.db` and `main.db`, with no file of its own.
- A change by the user is a decision in the sense of section 4. Changes of two different settings on two devices both stay.
- A new device takes the settings of its group when it joins. If it is the first of its group, its own settings are the start.
- Not in the sync: the sign-in, the name and ID of the device, and what belongs to one device only.
- A device ignores a setting that it does not know, and keeps the row for the others. LIME for macOS and DIME 2 need common names for the same setting (**to build**).

### Recent emoji and English words

**Decided by the owner (January 1, 2027):** both stay inside the database and have no file of their own. They go through bridge, merge, `outbound.db` and `main.db`.

- **Code:** both are in `lime.db` today. The recent emoji are in `emoji_user` (last use and number of uses), and the English scores are in `dictionary` (`score`).
- Only rows that the user used go into the sync, not the list of English words.
- **Code:** the keyboard of the iPhone still takes its English suggestions from iOS and does not learn them. Until LIME 7 replaces them, as decided, synced English scores change nothing there.
- An English word follows section 4, as a learned word. For an emoji, the later last use and the higher number of uses win. This is the only place where a time decides. A wrong clock can change the order of the recent emoji and nothing else.

### Old copies and recovery

**Decided by the owner (January 1, 2027):** some old versions stay, and the next merge runner finds a fault and does the recovery. The user does nothing.

| File | Old copies |
|---|---|
| Bridge | **Proposed:** 3, made and deleted by its own device only |
| `main.db` | **Proposed:** 3, made and deleted by the merge runner |
| `outbound.db` | None. It holds the changes of several versions already, and can be made again from `main.db` |

- The name of an old copy has its version, for example `main-109.db`. A device never reads an old copy in a normal run.
- Copies are counted by version, not by days. A group of computers that was off for a holiday keeps all its copies.

The runner checks each file before it merges: it can be opened, it passes the SQLite check, and its version and number of rows fit what was recorded before.

1. **`main.db` is damaged, missing or old:** the runner starts from the newest good file among `main.db` and its old copies. It then merges all bridges and makes a new version, higher than each one that it knows.
2. **A bridge is damaged, or has fewer rows than `main.db` recorded for it:** the runner also merges the newest good old copy of that bridge. To merge a row twice changes nothing. The device writes its bridge again in its next run.
3. **No good `main.db` at all:** the runner builds it from the bridges and its own `lime.db`.

**The worst case (decided):** the next runner builds `main.db` and `outbound.db` again. Each device then takes the full `main.db` once and goes back to the small daily delta. Typing goes on, because each device works with its own `lime.db`. New words of other devices arrive some runs later. A word is lost only if the bridge of its device, the old copies of that bridge and every `lime.db` that has the word are all gone.

Old copies do not undo what a merge already wrote into the `lime.db` of a device. The safety backup on each device is for that.

### Versions

- Each merge gives `main.db` the next version. The runner takes one more than the highest version that it finds in `main.db`, `outbound.db`, any bridge or its own `lime.db`.
- Each merge also has a random code. Two runners can make the same version; the code tells them apart. `outbound.db` has the version and the code of its `main.db`.
- `main.db` records, for each bridge, the change number that it has merged. Each bridge counts its changes.
- `outbound.db` lists the versions with codes that it can start from. The oldest is the running base: **decided**, the oldest version that any active device has. A device whose version and code are in the list applies `outbound.db`. Any other device takes `main.db`.

## 3. The daily run

1. A device reads `outbound.db` if it is newer than what it has applied. It merges the rows into its own `lime.db` and records the version and code in the same transaction. It ignores a file with a lower version.
2. It writes its bridge and uploads it once a day, if it has changes.
3. If a merge is due and there is no valid claim, it becomes the merge runner. Any active device can do this; none is fixed. It writes the claim.
4. The runner merges the bridges and its own published rows into `main.db`, updates `outbound.db`, applies the result to its own `lime.db`, and removes the claim.

A merge is due if a bridge has another change number than `main.db` records for it, or if the version or code of `main.db` and `outbound.db` do not match, or if one of them is missing or older than a version that the device knows. So an overwrite is also repaired on a day when nobody typed.

**Hold period (decided):** while a device sees a valid claim, it uploads no new bridge. It keeps learning and uploads after the claim ends.

**The claim** has its own random code. Each device saves when it first saw a claim, and counts the limit from then, also over several starts of the program. After the limit the claim is ignored. The limit is **10 minutes** (**decided by the owner, January 1, 2027**). A runner stops if its own time is over when it wants to publish, for example after the computer slept. It removes only its own claim.

**Check before the upload (proposed):** LIME talks to the service directly, so the runner reads the version of `main.db` at the service again right before it uploads. If it is not the version that it started from, another runner was faster. It then uploads nothing and starts again in its next run. This makes an overwrite rare. Section 5 covers what is left.

### When

**Decided:** phones are on all the time, computers only for part of the day. Computers send during the day and a phone merges at night.

| When | What happens |
|---|---|
| A computer starts or wakes | It reads `outbound.db` and sends its bridge right away |
| During the day | Phones read and send when the system lets LIME run |
| At night | A phone claims and merges, if possible while charging |
| In the morning | The first active device looks for the merge of last night. If there is none, it claims and merges. This can be a computer |

- The date is used only to plan the runs. A wrong date makes a run early or late, and changes no result.
- **Proposed:** the first device in the morning waits a few minutes, so that the cloud service can deliver a merge of last night.
- **Proposed:** 立即同步 sends, merges and reads at once, and waits while another claim is valid.
- Expected delay: most words arrive the next day. Words typed on a computer after it has sent go out the next day it is on.

## 4. Which change wins

A decision of the user and a normal use are different things. Only decisions have a version.

Each row has two marks and a count:

- **The decision mark:** the last time the user added, removed, moved or added the word again. It has the version that the device knew, a step, and the state: there or removed.
- **The rejection mark:** the last time the user rejected the word, so that its count went down. It has the version and a step.
- **The count** of uses. A normal use changes only the count, and keeps both marks.

A new decision or rejection takes the version that the device knows now. If the row has a mark of the same or a higher version, it takes that version and one step more. So a later change on one device is always higher than the one before.

For the same word this order decides. The first difference wins:

1. The decision mark: higher version, then higher step, then removed over there.
2. The rejection mark: higher version, then higher step.
3. The higher count.
4. The device ID, then the change number.

| The same word | Result |
|---|---|
| Removed on the PC at version 90, used on the phone at version 91 | Removed. A normal use never brings back a removed word |
| Removed at version 90 and added again on the same device, then used | There |
| Rejected and used again on the phone, removed on the PC | Removed |
| Removed on two devices, and added again on one of them later | There, if that device knew the other removal or made the last step at the same version |
| Rejected on the PC, count from 10 to 5; used on a laptop that was offline, count 12 | 5 |
| Used on two devices, counts 7 and 9, one of them offline for months | 9. Uses are not added |

The result is the same in any order and when repeated, and it needs no clock. A row that a device writes is never lower in this order than the row that it replaces. So the latest rows of all bridges always give the same result as all changes one after another.

- A decision about a phrase counts for all its key codes. A pair and its count travel together.
- A new language model, an upgrade or a local clearing of the learning is no change of the user. It makes no row, no mark and no removal.
- Records from before the sync have no marks, so they are the lowest. A removal without a version wins over a word without a version. A new device needs no other rule.
- **The limit:** if two devices decide differently about one word and do not know of each other, one decision wins. The user can decide again.

## 5. Two runners at the same time

A device does not know that it is disconnected, and it can miss a claim. So two devices can merge at the same time, and the cloud service can replace the file of one with the file of the other. A computer that wakes after months can also upload an old result as a new file. **Decided: this is accepted, and the next run repairs it.**

Example: `main.db` has version 110. A laptop wakes after three months and its waiting upload replaces it with version 20.

1. Each device knows a higher version and ignores the file.
2. The next device that runs sees version 20 and that the bridges have newer change numbers than it records.
3. It merges all bridges and makes version 111. Nothing is lost.
4. The devices do not find their version in the list of the new `outbound.db`, so they take `main.db` once.

This works also if the laptop itself is the next runner, and if the devices that made the changes are switched off.

### Rules that make this safe

All are **proposed** details.

1. **A file that cannot be read does not stop the others.** The runner goes on without that bridge. `main.db` records only what was merged, so the bridge is merged when it can be read. If `main.db` is not downloaded yet, the runner waits for the next run. If it stays unreadable, the runner recovers it (section 2).
2. **No live database in the cloud folder.** A file is built locally, closed, and then put in place. To read, LIME first copies the file and checks it. A damaged file changes nothing in `lime.db`.
3. **Two files for one name.** Google Drive allows two files with the same name, and a service can make a conflict copy. LIME updates a file by its ID and does not create a second one if one exists. If there are two, the runner merges a valid copy of `main.db` in the same way, and then deletes it. It deletes copies of `outbound.db`. A second bridge with the same device ID that is no older version of it means that two devices use one ID. Both are merged, and each device then takes a new ID.
4. **A restore gives the device a new ID** and makes it take `main.db`. The rows keep their marks, so an old backup does not bring back what was removed later.
5. **A newer file format** of any file stops the sync of an older program before it writes anything.
6. **Typing goes first.** The merge works in short write steps. A learned word that finds the database busy waits and is written later. It is never dropped.

## 6. Absent, dead and removed devices

- **Decided:** a device can be away for months or years and still sync correctly. No device expires.
- **Decided:** a device that is too far behind for `outbound.db` takes `main.db` once, merges it, and sends what it learned.
- **Proposed:** after 14 missed merges a device no longer holds the running base back. This only keeps `outbound.db` small.
- **Decided:** a dead device stops nobody, and its bridge stays. What it had not sent is lost with it.
- **Decided:** LIME keeps the list of devices itself, from the bridges in the folder. The user can remove a device and never has to. There is no separate list file, because every device would write to it.
- **Proposed:** to remove a device hides it from the list. Its bridge stays, because it can be the only source of its words. Another device writes the removal into its own bridge, and `main.db` and `outbound.db` carry it.
- **Proposed:** a removed device that comes back stops its sync and says so. If the user turns sync on again there, it gets a new ID.
- To remove a device does not stop its access to the cloud folder. The screen says so.

## 7. Setup

**Decided:** the user chooses a cloud service, not a folder. The first device seeds the folder of LIME. Every other device chooses the same service and account, and LIME checks if the seeded database is there.

### Choose the service

**Decided by the owner (January 1, 2027):** LIME 7 and DIME 2 offer two services, Google Drive and OneDrive. Both exist on every platform. iCloud and Dropbox are not offered. The user signs in and authorizes LIME. There is no server of LIME: each device talks to the service of the user directly.

| | Google Drive | OneDrive |
|---|---|---|
| Access that LIME asks for | `drive.file`: only files that LIME created, or that the user opened with it | `Files.ReadWrite.AppFolder`: only the folder of LIME |
| Folder | LIME creates it | The service creates it under `Apps` |
| Phones | Sign-in | Sign-in |
| Computers | Sign-in. A file that a computer puts into its synced folder is probably not visible with `drive.file` (**not tested**) | Sign-in |

- This replaces the earlier plan to use the cloud app of the phone through the file picker. Developers report that on iPhone the folders of Google Drive and OneDrive cannot be picked by another app.
- **Decided by the owner (January 1, 2027):** every device signs in, computers too, for both services. Then the setup is the same on every device, the user does not need the sync program of the service, and LIME knows when a file has arrived at the service.
- The sign-in page is opened in the browser of the system. LIME never sees the password. The sign-in is stored in the protected storage of each system, never in `lime.db`, in a sync file or in a backup.
- The sign-in is in the settings app. The keyboard itself does not sign in.
- LIME and DIME 2 use one common registration at each service, so that both see the same files (**not tested**). **Decided:** the registration is new. The one of the old LIME for Android is not used again.
- The terms of Google do not allow developer credentials in an open source project. So they are not in the repository. The official builds add them at build time. It is not established that this meets the terms of Google. Who builds LIME from the source needs an own registration for the sync, and everything else works without one.
- **Cost:** none for the user. Google says that the standard level of the Drive API has no cost and needs no billing account. The charges from April 1, 2027 apply only to projects that choose the paid level. Above the limit of the standard level, requests are slowed down, so LIME tries again later. The limit is 1,000,000 units in a minute for all users together. A daily sync of one device needs about 1,500 (**estimate**), so devices start at different minutes.
- **Decided:** a service can have more than one account. The user chooses the account at the sign-in. LIME shows its name on the 同步 page. All devices must use the same account.
- OneDrive of a company or school: the documents of Microsoft disagree on whether the folder access works there (**not tested**). A company can also block the authorization. A note says that a company or school may be able to read the files, and that the access ends when the user leaves.
- If the authorization ends, LIME says so and asks for a new sign-in. Typing and learning go on, and the next sync carries everything.
- The user can sign out on the 同步 page. The files in the cloud stay.
- LIME for Android had a sign-in of this kind for its backup to Google Drive and Dropbox until version 5. The old code cannot be used again, because the services changed their interfaces.

### First device or join

**Decided by the owner (January 1, 2027):** the setup is the same on a phone and on a computer, also right after a fresh installation. LIME finds out by itself if this is the first device. The user is not asked. A sync group is all devices that use the same account and service.

1. The user chooses the service and signs in.
2. LIME asks the service for the list of its files. This is the real state at the service, not that of a local folder that may still be downloading.
3. LIME shows the account and what it found, with one button to start:

| LIME finds | What it does |
|---|---|
| No files | This is the first device. LIME says that this account has no sync data yet, and seeds the folder |
| A sync group | LIME shows its devices with their last sync date and joins: it merges `main.db` and writes its own bridge. It never seeds over a group |
| Bridges without a usable `main.db`, for example because the first device stopped half way | LIME joins and builds `main.db` from the bridges |
| Files of a newer format | LIME asks for an update and changes nothing |
| No answer from the service | LIME does not decide. It tries again later and never takes this as "no files" |

- The name of the account is shown before the start, because a wrong account looks like a first device. The user can then sign in with the other one.
- This needs a sign-in on computers too. A synced folder cannot tell "no files" from "not downloaded yet".
- The user can skip the setup and do it later on the 同步 page. Typing works without it.
- A device that already has learned words keeps them in both cases. They are merged with those of the group.
- **Proposed:** the group has a random ID inside its files. LIME never merges two groups without a question, for example after a change of the account.

**Seed.** LIME creates the folder, writes `main.db` from the learned records and removals of this device, and writes its own bridge with all of them. When the service confirms the upload, it tells the user to turn on sync on the other devices, with the same service and account.

- Which device is first makes no difference. Each later device keeps its data and adds it.
- If two devices seed at the same time, the next merge adds the rest from the bridges.

## 8. Backup, restore and 合併

These are separate from the daily sync and use a file that the user keeps.

- **Decided:** the texts of 合併 in the shared design. 合併 keeps the data of the device and adds the backup.
- **Decided:** an optional password for backup and restore, off by default. It does not protect the sync files, which are plain SQLite.
- **Decided by the owner (January 1, 2027):** the sync files have no password and no encryption of their own. They are in the account of the user, which has its own sign-in. They hold words that the user typed, also removed ones. The cloud service and everyone with access to the account can read them, and the 同步 page says so. LIME never learns in password fields.
- **Proposed:** 還原 pauses the sync on that device until the user turns it on again, and says why. Else the next run brings back what the restore removed.
- **Proposed:** LIME makes a safety backup before 還原, before 合併 and before the first merge of `main.db`. The daily runs keep their own, so that they do not push out the others.
- **Code:** the Mac makes a safety backup before 還原 and keeps three (`SafetyBackup`). Android and iPhone make none.
- **Code:** no screen on a phone offers 合併. `lime_merge_files` is wrapped on all platforms.

## 9. Screens [to build]

All labels are **proposed**, except those of 合併.

| Place | Content |
|---|---|
| 同步 page | Off at first. Service and account, 立即同步, last merge, last error, the list of devices with the last sync of each and a way to remove one, and a line that the files hold words that the user typed |
| First setup of LIME on each phone and computer | The same sync step: the service, the sign-in, then what LIME found. It can be skipped |
| After 還原 | Sync is paused, and why |
| An input method was removed by another device | Its name |

If another device removes the active input method, LIME changes to the first enabled one.

## 10. Platforms [to build]

### 10.1 Android

- One WorkManager job each day, if possible at night and while charging, a run when the app opens, and 立即同步. The system can delay the job. A force stop ends it until the app opens.
- The settings app signs in to the service (section 7). It can read and write all files of the folder, so a phone can be a merge runner.
- After a merge into `lime.db` the keyboard reads its caches again.

### 10.2 iPhone and iPad

The keyboard has its own database, and the app has another one. The exchange between them stays as it is. Only the app syncs.

| | With Full Access | Without Full Access |
|---|---|---|
| Words learned in the keyboard | Reach the app when the keyboard closes (**Code**), and then the bridge | Do not leave the keyboard, so they are not in the sync |
| Words from other devices | Arrive when the keyboard opens (**Code**) | Arrive too (**Code**) |
| Who can ask iOS for a run | The keyboard and the app | Only the app |

- iOS promises no run each night. The morning rule of section 3 covers a missed one. A test of one week on a real iPhone comes before any promise.
- The merge holds the lock between keyboard and app. If iOS ends the time of a background run, the merge stops, changes nothing and releases the lock.
- Files must be readable in a background run on a locked iPhone. The restore path uses complete protection, which does not allow that.
- **To build:** the exchange must also carry lower counts, removed words, removed input methods, changed tables and the versions of the rows. **Code:** today it only raises counts, except after a reset, so the keyboard would keep an old high count.
- The app and the keyboard keep their own copies, because without Full Access iOS does not let the keyboard write to the shared one, and learning there would stop.
- **Proposed:** words that the keyboard learned before the user allowed Full Access go to the app after that, and then into the sync.

### 10.3 macOS

- The input method runs while the user types with LIME. A timer in it, and the wake of the Mac, start a run. If LIME does not run, there is no sync that day.
- The Mac has one `lime.db`. The merge is a transaction in it while the user can type.
- The sign-in is made in the settings app. The input method must be able to use it, because it does the daily run.
- **Decided by the owner (January 1, 2027):** the Mac follows the removals of other devices as the phones do, for 大易 and for every other input method. The user can download a removed one again. Only on Windows do 行列, 注音, 倉頡 and 大易 stay, because they are installed with DIME 2 and registered in Windows.

## 11. What must be built first in lime-core

This list comes from a reading of lime-core by DIME. The shared design has the details.

- `ngram` has no column `userversion`, and no place for the two marks, the source device or the change number. Every writer of `ngram` must keep them, for changes of the user only.
- Removals are not all recorded today. Some writers delete the row.
- Today's merge keeps the larger count, and its result for the order of phrases depends on the order of the merges. Section 4 replaces it.
- The records of what a device has applied, the device ID, the four files, and the replacement of a file under a fixed name.
- A shared way to know the keyed words of the 大易 of Windows. DIME does not send its own ones, and it passes on those of LIME unchanged.

**Code:** LIME calls `lime_table_decide` after an installation or removal by the user, in a second step. If the app stops between the two steps, the other devices do not learn of it. Both must be saved together.

## 12. Off or limited

Nothing of the sync exists yet, so nothing is switched off. With this design:

- Words learned on an iPhone without Full Access do not leave its keyboard.
- No platform guarantees a run each day.
- Uses of one word on two devices are not added.
- If two devices decide differently about the same word and do not know of each other, one decision is lost (section 4).
- A device that is not signed in cannot sync. A build from the source has no sync without an own registration.
- iCloud, Dropbox and other folders are not offered.
- Until DIME 2 has the own tables and the 自建詞庫 of the user in `lime.db`, these do not sync with Windows.
- On the iPhone, synced English scores have no effect until LIME 7 replaces the suggestions of iOS.

## 13. Tests [to build]

| Platform | Test |
|---|---|
| All | Two runners at once; the late file replaces the newer one; all rows are on all devices after the next run |
| All | The same bridges in each order, and twice: the same rows |
| All | A removed phrase stays removed after a device returns from a long absence |
| All | An old `main.db`, an old `outbound.db` or both come back after months, with each device as the next runner and no typing: nothing is lost, and a removed phrase stays removed |
| All | `main.db` not downloaded; a bridge that stays unreadable; a newer format; `main.db` and `outbound.db` of two different runs |
| All | A runner stops after each step; its claim ends also if the program starts only once a day |
| All | A damaged `main.db`, a damaged bridge and a bridge with missing rows: the next runner recovers each one without a question to the user |
| All | Wrong clocks on one device: no change in any result, except the order of the recent emoji |
| All | A restore of an old backup does not win over newer changes |
| All | Seed, join, two seeds at once, wrong account; the first device stops after its bridge or after `main.db` |
| All | An imported table reaches every device, also a new one; the note arrives before the file; a newer import shows 更新 and changes nothing before the user starts it; a removal removes the table; two different tables in one place: no table is lost |
| All | A new device gets all tables of the group, from GitHub and from the folder `tables`; GitHub is not reachable: the words arrive and the tables follow |
| All | Two devices with different versions of the language model: the learned rows arrive on both, and no row of the model that the user never used is in a sync file |
| All | A word added by hand reaches every device and stays after an upgrade of the table; its removal removes it everywhere |
| All | A user table with 100,000 rows: its file is uploaded once; one added word then sends one row; a row from another device is not sent back |
| All | A table from before LIME 7 becomes a user table on one device: the LIME table of another device stays |
| All | Settings: a change reaches the devices of the same group only; two different settings changed on two devices both stay; a new device takes those of its group |
| All | Remove a device; it comes back; a dead device stays in the list |
| iPhone | A lower count and a removal reach the keyboard. Typing during a merge, a stop at each step, a locked phone, Full Access off and on, one week of daily use |
| Android | Typing during a merge, battery saver, force stop, a restart |
| All | A removed input method disappears on phones and the Mac, and stays on Windows if it came with DIME 2 |
| All | Two runners: the slower one finds a newer `main.db` at the service and uploads nothing; two files with one name on Google Drive |
| Each service | LIME on a phone sees the files of LIME on a computer and of DIME 2; the authorization ends and is renewed |
| macOS | The input method not running for days; typing during the first merge of `main.db` |
| Each service | Delay of a small file, two uploads of one name, files that are not downloaded, offline use |
| Pairs | Each LIME platform with each other and with DIME 2 |

### Not checked

- How long each cloud service needs to deliver a file, and what it does when two devices upload one name.
- The size of the files with real learned data.
- The limited permission of each service, and if all LIME and DIME programs see the same files with it. This is the first thing to try before anything else is built.

## 14. Open for the owner

One point is still open: whether the pick counts (`@#dayi/`) and keyed words (`#d/`, `#e/`) of the 大易 of Windows sync. DIME does not send them until this is decided. What is marked **proposed** is a technical choice that LIME and DIME 2 settle while they build and test it.
