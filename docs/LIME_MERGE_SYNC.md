# Daily sync, backup and restore in LIME 7 (Android, iPhone, iPad, macOS)

LIME 7 and DIME 2 share one engine (lime-core), one database format and one live `lime.db` on each device. The input tables, the language model and the learning are all in it. The sync only carries rows of `lime.db` between devices. It adds no second live database and no schema for one platform.

The database rules belong to the shared design, [DESIGN_MERGE_SYNC.md](../native/lime-core/docs/DESIGN_MERGE_SYNC.md) in lime-core. DIME 2 has its own page for Windows. This page has the design as the owner decided it, and the LIME parts.

**Marks.** **Decided**: the owner said it or confirmed it. **Proposed**: not answered by the owner yet. **Open**: not decided. **Code**: a fact read in the source of `lime7` at `70645726a`.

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
| A removed input method | Yes, it is removed on all devices | **Decided** |
| The language model and supplied tables | No. They come with the app or are downloaded again | **Decided** |
| The 大易 of Windows | No. The 大易 of LIME syncs between LIME devices | **Decided** |
| Settings | Decided on December 28: phone to phone and desktop to desktop, each setting by itself. To be confirmed for this design | **Open** |
| Tables that the user imported | For a new device, in `main.db` only | **Open** |
| Rows that the user added to a supplied table, recent emoji, scores of English words | Not part of the new design so far | **Open** |

## 2. The files

Cloud storage works on whole files, and each device works on a local copy. A file lock on one device is not visible on another. So the design does not depend on locks.

| File | Writer | Readers | Content |
|---|---|---|---|
| `bridge-<id>.db` | That device only | The merge runner | The changes of this device (inbound delta), and what it has applied |
| `outbound.db` | The merge runner only | All devices, read-only | The changes of all devices since the running base (outbound delta) |
| `main.db` | The merge runner only | The merge runner, and a new or long-absent device | All merged records |
| claim | The merge runner | All devices | Who is merging, and since when |

- **Decided:** the databases are plain SQLite with fixed names. They need no version in the file name, no day code and no kept copies. Versions are on the rows.
- **Decided:** each row has its source device, the running number of that device and the time of the change.
- **Decided:** the running base is the oldest version that any active device has. `outbound.db` starts there. It is one number for each source device, not one number for all.
- **Proposed:** `<id>` is a random device ID. The name of the device is inside the database, because a file name is visible to others who share the folder.

## 3. The daily run

1. A device reads `outbound.db` if it has changed. It merges the rows it lacks into its own `lime.db`, and records what it has applied in the same transaction.
2. It writes its changes, and what it has applied, into its own bridge, and uploads it once a day.
3. If a merge is due and there is no valid claim, it becomes the merge runner. Any active device can do this; none is fixed. It writes the claim.
4. The runner merges the bridges into `main.db`, updates `outbound.db` from the running base, and removes the claim.

**Hold period (decided):** while a device sees a valid claim, it uploads no new bridge. It keeps learning into its own `lime.db` and uploads after the claim ends. Two runners then usually read the same bridges and get the same result.

**Time limit:** a claim ends after a limit, so a runner that was closed or cut off stops nobody. The length is **open**. **Proposed:** each device counts the limit from the moment when it first saw the claim, because the clock of another device can be wrong.

### When

**Decided:** phones are on all the time, computers only for part of the day. Computers send during the day and a phone merges at night.

| When | What happens |
|---|---|
| A computer starts or wakes | It reads `outbound.db` and sends its bridge right away |
| During the day | Phones read and send when the system lets LIME run |
| At night | A phone claims and merges, if possible while charging |
| In the morning | The first active device looks for the merge of last night. If there is none, it claims and merges. This can be a computer |

- Sending and merging are each due once per calendar day. Nothing is sent or merged if nothing changed. A new "applied" record is a change too, so that a device that only reads still reports.
- **Proposed:** the first device in the morning waits a few minutes, so that the cloud service can deliver a merge of last night.
- **Proposed:** 立即同步 reads, sends and merges at once, and waits while another claim is valid.
- Expected delay: most words arrive the next day. Words typed on a computer after it has sent go out the next day it is on.

## 4. Two runners at the same time

A device does not know that it is disconnected, and it can miss a claim. So two devices can merge at the same time, and the cloud service can replace the file of one with the file of the other. **Decided: this is accepted.**

- **Same bridges, same result.** The replacement changes nothing.
- **Different bridges.** The file that stays can lack rows that only the other runner saw. They are still in the bridge of their device. The next run merges them again, and devices that already have them skip them.

Example: A starts at minute 0 and loses its connection. Its claim ends, B merges and finishes at minute 12. The files of A arrive at minute 15 and replace those of B. Rows that only B had read come back with the next run.

### Rules that make this safe

1. **The same merge gives the same result,** in any order and when repeated. For the same record the later change wins; with equal times, the device ID and then the running number decide. A removal is a change and stays as a row.
2. **Proposed:** a device removes a row from its bridge only after every active device has applied it. `outbound.db` carries what each device has applied, so that a device can know this.
3. **Proposed:** a runner never publishes less than it knows. It merges `main.db`, all bridges and its own `lime.db`. If `main.db` or a bridge is there but cannot be read, for example because it is not downloaded yet, the runner does not publish.
4. **Proposed:** no gaps. Each file states, for each source device, which range it covers. A device that lacks an earlier part does not mark a later part as applied. It takes `main.db`, or waits for the next run.
5. **Proposed:** `main.db` keeps each removal and each device's last merged number without a time limit.
6. **Proposed:** no live database in the cloud folder. A file is built locally, closed, and then put in place. To read, LIME first copies the file. A damaged file changes nothing in `lime.db`.
7. **Proposed:** the runner may delete conflict copies of `main.db` and `outbound.db` after it has merged every bridge. A conflict copy of a bridge means that two devices use one ID. Its rows are merged first, and one device gets a new ID.
8. **Proposed:** a restore gives the device a new ID and makes it read `main.db`, because its old numbers no longer fit.

## 5. Absent, dead and removed devices

- **Decided:** a device can be away for months or years and still sync correctly. No device expires.
- **Decided:** a device that is too far behind for `outbound.db` takes `main.db` once, merges it, and sends what it learned.
- **Proposed:** the limit is 14 missed merges for every device. It counts merges, not days, because no merge runs while all devices are off. After that a device no longer holds the running base back.
- **Decided:** a dead device stops nobody, and its bridge can stay forever. Its rows are merged already and the file never changes. What it had not sent is lost with it.
- **Decided:** LIME keeps the list of devices itself, from the bridges in the folder. The user can remove a device and never has to. There is no separate list file, because every device would write to it.
- **Proposed:** to remove a device, another device writes the removal into its own bridge. The next runner merges the last rows of the removed device, notes the removal in `main.db` and `outbound.db`, and deletes its bridge.
- **Proposed:** a removed device that comes back stops its sync and says so. The user can turn sync on again there.

## 6. Setup

**Decided:** the user chooses a cloud service, not a folder. LIME finds the services that are present and creates its folder. The first device seeds it. Every other device chooses the service, and LIME checks if the seeded database is there.

### Choose the service

| | Computers | Phones |
|---|---|---|
| How LIME finds it | The synced folder of iCloud Drive, OneDrive, Google Drive or Dropbox. Not the program: it can be installed without an account | The installed apps come first in the list. That gives no access to the files |
| Access | A folder on the disk | iCloud on iPhone without a sign-in. The others probably need a sign-in inside LIME (**open**) |

- **Proposed:** computers also offer 其他資料夾, for example for a network disk.
- A synced folder does not prove that an account is signed in. A service can also have more than one account. The user confirms the account, and LIME shows when the last file of another device arrived.
- LIME and DIME 2 must use the same folder name and place in each service. The name is **open**.
- **Not tested:** whether the iCloud folder that an iPhone app can write without a question is visible to DIME on Windows. If not, iCloud serves Apple devices only.
- **Proposed order:** iCloud and OneDrive first. Google Drive waits until it is known that a phone can read the files that a computer put there.

### Seed or join

| LIME finds | What it does |
|---|---|
| A `main.db` that passes its check | Shows the devices with their last sync date, as far as their bridges have arrived. After the user confirms, it merges `main.db`, writes its own bridge and turns sync on |
| Any bridge, or a `main.db` that is not complete or not downloaded yet | Waits and says so. It never seeds over it |
| Files of a newer format | Asks for an update of LIME and changes nothing |
| Nothing | Asks if this is the first device. If not, the user chooses again, or LIME checks again later |

**Seed.** LIME creates the folder, writes `main.db` from the learned records and removals of this device, and writes its own bridge with all of them. When the upload is complete, where the service can report that, it tells the user to turn on sync on the other devices, with the same service and account.

- Which device is first makes no difference. Each later device keeps its data and adds it.
- If two devices seed at the same time, the next merge adds the rest from the bridges. A second `main.db` that the service kept as a conflict copy is not deleted before both bridges have arrived.
- "Nothing" and "not downloaded yet" can look the same just after a sign-in. This is why LIME asks, and does not decide by itself.

## 7. Backup, restore and 合併

These are separate from the daily sync and use a file that the user keeps.

- **Decided:** the texts of 合併 in the shared design. 合併 keeps the data of the device and adds the backup.
- **Decided:** an optional password for backup and restore, off by default. It does not protect the sync files, which are plain SQLite. Whether the sync files need protection is **open**. They hold words that the user typed.
- **Proposed:** 還原 pauses the sync on that device until the user turns it on again, and says why. Else the next run brings back what the restore removed.
- **Proposed:** LIME makes a safety backup before 還原, before 合併 and before the first merge of `main.db`. The daily runs keep their own, so that they do not push out the others.
- **Code:** the Mac makes a safety backup before 還原 and keeps three (`SafetyBackup`). Android and iPhone make none.
- **Code:** no screen on a phone offers 合併. `lime_merge_files` is wrapped on all platforms.

## 8. Screens [to build]

All labels are **proposed**, except those of 合併.

| Place | Content |
|---|---|
| 同步 page | Off at first. Service and account, 立即同步, last merge, last error, the list of devices with the last sync of each and a way to remove one, and a line that the files hold words that the user typed |
| First setup of LIME on a new device | Offers to join an existing sync before the other steps |
| After 還原 | Sync is paused, and why |
| An input method was removed by another device | Its name |

If another device removes the active input method, LIME changes to the first enabled one.

## 9. Platforms [to build]

### 9.1 Android

- One WorkManager job each day, if possible at night and while charging, a run when the app opens, and 立即同步. The system can delay the job. A force stop ends it until the app opens.
- Access to the cloud files is **open** (section 6). If a phone cannot read and write all files of the folder, it cannot be a merge runner.
- After a merge into `lime.db` the keyboard reads its caches again.

### 9.2 iPhone and iPad

The keyboard has its own database, and the app has another one. The exchange between them stays as it is. Only the app syncs.

| | With Full Access | Without Full Access |
|---|---|---|
| Words learned in the keyboard | Reach the app when the keyboard closes (**Code**), and then the bridge | Do not leave the keyboard, so they are not in the sync |
| Words from other devices | Arrive when the keyboard opens (**Code**) | Arrive too (**Code**) |
| Who can ask iOS for a run | The keyboard and the app | Only the app |

- iOS promises no run each night. The morning rule of section 3 covers a missed one. A test of one week on a real iPhone comes before any promise.
- The merge holds the lock between keyboard and app. If iOS ends the time of a background run, the merge stops, changes nothing and releases the lock.
- Files must be readable in a background run on a locked iPhone. The restore path uses complete protection, which does not allow that.
- The keyboard must also get removed words, removed input methods and changed tables. Whether the present exchange brings removed words is **not checked**.

### 9.3 macOS

- The input method runs while the user types with LIME. A timer in it, and the wake of the Mac, start a run. If LIME does not run, there is no sync that day.
- The Mac has one `lime.db`. The merge is a transaction in it while the user can type.
- macOS can ask the user once for access to a cloud folder.
- **Proposed:** the built-in 行列, 注音 and 倉頡 stay when another device removes them, as in DIME. Whether 大易 stays is **open**.

## 10. What must be built first in lime-core

This list comes from a reading of lime-core by DIME. The shared design has the details.

- `ngram` has no source device, running number or change time. They need a place, and every writer of `ngram` must keep them.
- Removals are not all recorded today. Some writers delete the row.
- Today's merge keeps the larger count, not the later one, and its result for the order of phrases depends on the order of the merges. Rule 1 needs a change.
- **Open:** a count that was lowered because the user rejected a word. "The later change wins" keeps it low. The older proposal, where the side with more rejections wins, does not fit rule 1.
- The records of what a device has applied, a count of merges, the device ID, the four files, and the replacement of a file under a fixed name.

LIME must also record each installation and removal of an input method by the user with `lime_table_decide`. The wrappers exist (**Code**).

## 11. Off or limited

Nothing of the sync exists yet, so nothing is switched off. With this design:

- Words learned on an iPhone without Full Access do not leave its keyboard.
- No platform guarantees a run each day.
- Uses of one word on two devices are not added.
- A wrong clock can make an older change win.
- A device without its cloud service cannot sync.

## 12. Tests [to build]

| Platform | Test |
|---|---|
| All | Two runners at once; the late file replaces the newer one; all rows are on all devices after the next run |
| All | The same bridges in each order, and twice: the same rows |
| All | A removed phrase stays removed after a device returns from a long absence |
| All | A gap in `outbound.db`; `main.db` not downloaded; a damaged file; a newer format |
| All | Seed, join, two seeds at once, wrong account |
| All | Remove a device; it comes back; a dead device stays in the list |
| iPhone | Typing during a merge, a stop at each step, a locked phone, Full Access off and on, one week of daily use |
| Android | Typing during a merge, battery saver, force stop, a restart |
| macOS | The input method not running for days; typing during the first merge of `main.db` |
| Each service | Delay of a small file, two uploads of one name, files that are not downloaded, offline use |
| Pairs | Each LIME platform with each other and with DIME 2 |

### Not checked

- How long each cloud service needs to deliver a file, and what it does when two devices upload one name.
- The size of the files with real learned data.
- The access of a phone to each service, and the limited permission that each service offers.

## 13. Open for the owner

1. How long a claim is valid.
2. Whether a sign-in on phones is acceptable, and for which service first.
3. Whether the user's own imported tables go into `main.db` for a new device.
4. Whether settings, added table rows, recent emoji and English scores sync too.
5. Which rule decides for a word that the user rejected.
6. Whether the sync files need a password.
7. Whether the Mac keeps 大易 when another device removes it.
