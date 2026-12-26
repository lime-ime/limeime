# Database Backup And Restore

## Purpose

This document records the expected archive layouts for LIME database exchange formats and the platform compatibility rules for backup and restore.

LIME has two different ZIP-based formats:

- `.limedb`: portable single-table import/export format.
- Full database backup: complete app database plus preferences.

These formats should not be treated as interchangeable.

## `.limedb` Table Export

`.limedb` is for one input-method table or the related-phrase table.

Expected archive layout:

```text
<tableName>.db
```

Examples:

```text
array.db
array10.db
custom.db
related.db
```

The inner entry should be a bare filename. It should not include app cache paths, external storage paths, package names, or `databases/`.

Current platform behavior:

| Platform | Export | Import |
|---|---|---|
| Android | Exports a bare `<tableName>.db` entry. | Accepts bare entries and older relative path entries such as `storage/emulated/.../array.db`. |
| iOS | Exports a bare `<tableName>.db` entry. | Accepts bare entries and relative path entries by locating a `.db` file and importing it through a temporary DB path. |

Compatibility rule:

- Keep import tolerant of older `.limedb` files that contain relative Android cache paths.
- Do not emit those paths in new exports.

## Full Database Backup

Full backup is for the runtime database and preferences, not a single input method.

Preferred shared layout:

```text
databases/lime.db
databases/lime.db-journal
shared_prefs.bak
```

`lime.db-journal` is optional. WAL/SHM files are not part of the intended backup contract.

Android currently exports this Android-compatible relative layout. It starts from absolute app paths, strips the app data root, and stores entries relative to that root.

Example Android source path:

```text
/data/user/0/net.toload.main.hd2026/databases/lime.db
```

Archive entry:

```text
databases/lime.db
```

iOS currently writes bare full-backup entries:

```text
lime.db
lime.db-journal
shared_prefs.bak
```

Both apps restore this layout too.

On iOS the keyboard has the current data, so it makes the backup. It first applies the changes that wait in the app, for
example a restore. If it cannot, the user sees an error and there is no backup file. The list of input methods in the
backup is the one of the app.

### Writing the Backup on Android

The user can choose an existing file. `openOutputStream(uri)` does not cut it since Android 10, so the end of a longer old
file would stay behind the new ZIP and damage it. `LIMEUtilities.writeDocument` writes every backup and export:

- It opens the document with `wt`. If the app that stores the file refuses that, it opens it with `w`.
- Before the first byte is written, it checks that the document is empty, and cuts it if not. If that is not possible or not
  known, nothing is written, the old file stays and the user sees an error.
- If the writing fails half way, the incomplete document is deleted. Success is shown only after the document is closed.

iOS makes the ZIP as a new temporary file and gives it to the system, so it never writes over an old one.

## Restore Compatibility

Restore should be more tolerant than export.

Accepted DB entry names:

```text
databases/lime.db
lime.db
```

Folders may come before all these names, for example `LimeBackup/databases/lime.db`: a computer or a browser unpacks the
backup by itself, and the user packs the folder again. So both apps compare only the end of the name:

- `lime.db`: the last part of the name.
- `lime.db-journal`: only the one in the same folder as this `lime.db`.
- `shared_prefs.bak`: the last part, and `preferences/lime_prefs.json`: the last two parts.

LIME for Android wrote all names with a slash at the start from 2015 to 2025 (`/databases/lime.db`), so one slash at the
start is ignored. A `\` counts as `/`, because some Windows programs write it. The files that a Mac adds
(`__MACOSX/.../._lime.db`) have another last part, so they are not used.

An archive without `lime.db` is refused. An archive with two or more is refused too, with a message of its own: LIME does
not guess which one the user wants.

## A Restore Never Loses The Present Data

Both apps work in this order:

1. Unpack the archive to a temporary file beside `lime.db`. A wrong checksum or a full disk ends the restore here.
2. Check the copy: it is an intact SQLite database, it has the tables of LIME, and its version is not newer than the app.
   Old layouts and old column names are accepted.
3. On Android, upgrade the copy to the present version.
4. Write the copy to the disk completely, close the live database and rename the copy over it. A rename replaces the file
   in one step, so there is always one complete `lime.db`.

If a step fails, `lime.db` is unchanged, the temporary files are deleted and the user sees an error. "回復原始設定"
replaces the file in the same way. If LIME is stopped, the next start deletes the temporary files. LIME deletes only
files with names that it gives itself.

On iOS, the restored copy gets a new `epoch_uuid` before it is put in place. The keyboard takes over the whole database
when it sees a new one. If the app is stopped or the disk is full before the database is published to the keyboard, the
app publishes it at the next start, when it goes to the background, and before a backup.

## A Damaged Database

On Android, if the live `lime.db` is damaged or cut off when LIME starts, LIME moves it to `no_backup/lime.db.damaged`,
starts with the default database and shows a message in the settings. This first file always stays, because it has the
words of the user. A later damaged file goes to `no_backup/lime.db.damaged2`, where only the newest one is kept. LIME must
never use Android's default error handler for a database: it deletes `lime.db`, also if only an attached import file is
damaged.

On iOS, the keyboard makes its database again from the one of the app if it is really damaged. It keeps the first damaged
file as `lime.db.damaged` beside it. A busy database, or one that cannot be read at the moment, is never replaced.

### The Database of Another App

LIME until 6.1.38 accepted the database of another app in a restore. LIME now looks at each start whether the tables are
there that every version of LIME had, with the same check as in a restore. If not:

- Android moves the file to `no_backup/lime.db.foreign` (then `.foreign2` and so on, all of them stay), starts with the
  default database and says that the restored file was not a LIME database. The notice is written before the file is
  moved, also for a damaged one. The words were lost in the restore already.
- On iOS, 6.1.38 could not publish such a database, because the table `custom` has other columns. So the last snapshot
  (`cold.limedb`, which LIME 7 deletes with its first publication) and the keyboard still have the words. The app puts the snapshot back before it publishes anything,
  keeps the other file as `lime.db.foreign`, and shows one message. There is one exception: when the user changed a
  setting of an input method after the wrong restore (its name, version or keyboard, or on and off), 6.1.38 did publish
  the database. The snapshot is then the wrong one too, the words are gone, and LIME changes nothing.
- If iOS cannot put the snapshot back (storage full, keyboard busy, snapshot damaged), the database stays closed and the
  list of the input methods says why. Nothing is published, so the keyboard keeps its words. With a damaged
  snapshot, a restore or a reset by the user still works and is published.
- On iOS, a restore refuses a backup that 6.1.38 made from such a database, if it was never published.

## One Task at a Time (Android)

An import, restore, reset or backup is a `DataTask`. In the whole app only one runs, a second one is refused with a
message. Restore, reset and all imports, also of a file that another app opens with LIME, run in the background and
belong to no screen: they go on when the user turns the phone or leaves the page, and the next screen shows the
progress and the result. While the database is on hold, a new screen or keyboard leaves it alone and does not wait.

A download can be cancelled until the import starts. It ends by itself after 15 seconds without a connection or 30
seconds without data.

## Alignment Plan

1. Keep `.limedb` exports as bare `<tableName>.db` entries on both platforms.
2. Change iOS full backup export to use `databases/lime.db` and `databases/lime.db-journal`.
3. Keep iOS restore tolerant of both `lime.db` and `databases/lime.db`.
4. Done: Android restore accepts bare `lime.db` and restores it into the Android database folder.
5. Add regression tests for:
   - Android restore of `databases/lime.db`.
   - Android restore of bare `lime.db`.
   - iOS backup archive entries using `databases/lime.db`.
   - iOS restore of old bare `lime.db` backups.

## Non-Goals

- Do not make `.limedb` contain `databases/`.
- Do not make full backups use external storage or cache paths inside the archive.
- Do not rely on absolute `/data/...` paths for normal backup interchange.
- Do not require `lime.db-journal` to exist for restore.

