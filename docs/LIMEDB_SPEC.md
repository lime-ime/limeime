# LIME `.limedb` Specification

## Purpose

`.limedb` is LIME's portable database exchange format for input-method data and related phrases.

It is used for:

- Sharing or backing up one input-method mapping table.
- Importing a downloaded or user-provided input-method table.
- Sharing or backing up the related-phrase table.

It is not a full application backup format. It does not replace `lime.db`, user preferences, keyboard layout assets, or runtime settings.

## Container Format

A `.limedb` file is a ZIP archive.

Current importers expect the ZIP archive to contain exactly one SQLite database file. The inner filename is not semantic, but LIME exports use:

- `<tableName>.db` for a single input-method table, for example `custom.db`.
- `related.db` for related phrases.

If a ZIP contains zero files or more than one file, import is rejected.

## SQLite Encoding

The inner file is a SQLite database.

Text values are stored as SQLite `TEXT`. LIME does not require a separate text encoding marker inside `.limedb`; SQLite stores text internally and exposes it as Unicode strings through the platform SQLite APIs.

## Single IM Table Export Format

LIME's current export format stores mapping rows in a table named `custom`, even when the exported source table is not `custom`.

Required table:

```sql
CREATE TABLE custom (
    _id       INTEGER PRIMARY KEY AUTOINCREMENT,
    code      TEXT,
    word      TEXT,
    score     INTEGER DEFAULT 0,
    basescore INTEGER DEFAULT 0,
    code3r    TEXT
);
```

Required meaning:

- `code`: input code.
- `word`: candidate text.
- `score`: user/runtime score.
- `basescore`: base score used by ranking.
- `code3r`: optional reverse/auxiliary code field.

The importer also accepts a direct table format where rows are stored in a table whose name matches the selected target table. For example, when importing into `dayi`, LIME first tries `custom`; if `custom` does not exist, it falls back to `dayi`.

## IM Metadata Table

A single-IM `.limedb` may include an `im` table. LIME uses this to import display/config metadata for the target IM.

Expected table:

```sql
CREATE TABLE im (
    _id        INTEGER PRIMARY KEY AUTOINCREMENT,
    code       TEXT,
    title      TEXT,
    desc       TEXT,
    keyboard   TEXT,
    disable    BOOLEAN,
    selkey     TEXT,
    endkey     TEXT,
    spacestyle TEXT
);
```

Current Android export copies matching `im` rows from the runtime database into the exported database. Current iOS export creates the same table and copies matching `im` rows.

Android and iOS both merge `im` metadata as part of `.limedb` database import. This applies to the user-facing `.limedb` flow and to the generic iOS `importDb` helper, so metadata behavior stays aligned across platforms.

Import behavior:

- Android imports `code, title, desc, keyboard, disable, selkey, endkey, spacestyle` from the source `im` table.
- iOS imports the same columns when the source has an `im` table and a row for the target table.
- `_id` is not a stable interchange value. Importers should assign fresh row ids.
- For a single-target import, Android and iOS rewrite incoming `im.code` to the selected target table name before insertion.

## Related Phrase Format

Related phrase `.limedb` files store rows in `related`.

Expected table:

```sql
CREATE TABLE related (
    _id       INTEGER PRIMARY KEY AUTOINCREMENT,
    pword     TEXT,
    cword     TEXT,
    score     INTEGER DEFAULT 0,
    basescore INTEGER DEFAULT 0
);
```

**The order of the columns is not fixed.** Android exports have `score` before `basescore`. Files from iOS, and from
phones whose database was upgraded to version 101, have `basescore` first. Both columns are numbers, so a copy by
position (`INSERT INTO related SELECT * ...`) exchanges them without an error. Always copy by column name.

Older files have other names for the score columns. The apps read these names too.

Meaning:

- `pword`: previous/source word.
- `cword`: related/candidate word.
- `basescore`: the supplied number, which gives the order before the user picks anything.
- `score`: how often the user picked the pair.

Related phrase import is separate from IM-table import. A related `.limedb` should be imported through the related import path.

## Keyboard Table

The `.limedb` import path does not import or update the `keyboard` table.

This is intentional current behavior. The imported `im.keyboard` value is only useful if the app already has a matching keyboard config in its runtime `keyboard` table or a hardcoded fallback for that keyboard code.

Consequences:

- Do not rely on `.limedb` to ship new keyboard layout definitions.
- Do not rely on `.limedb` to add `engkb`, `engshiftkb`, `imkb`, or layout-resource mappings.
- Keyboard configs must be provided by the app database migration/default seed or by code fallback.

Example: `wb` and `hs` can resolve `lime_abc` / `lime_abc_shift` because LIME seeds or falls back those keyboard configs in code. A custom `.limedb` that references an unknown `im.keyboard` code may import its mapping rows but fail to select the intended visual keyboard.

## Import Algorithm

For a single input-method import:

1. Unzip the `.limedb`.
2. Require exactly one inner SQLite database file.
3. Check the file before anything is changed: it is an intact SQLite database and has words for the target table. If not,
   show an error and change nothing.
4. In one transaction with the next two steps, clear the target mapping table when overwrite is requested.
5. Import mapping rows:
   - Prefer source table `custom`.
   - If `custom` is absent, use source table matching the target table name.
6. Import `im` metadata when present:
   - Delete existing target/incoming `im` rows.
   - Insert `code, title, desc, keyboard, disable, selkey, endkey, spacestyle`.
   - Do not copy source `_id`.
7. Do not import `keyboard`.
8. Reset runtime search/cache state after import.

If the user keeps the learned words, they are part of the same transaction: words with `score` above 0 are saved in
`<tableName>_user`, and after the import they are put back with their scores. The same table keeps the words of an input
method that was removed with "刪除時備份已學習記錄". A saved copy is deleted only after its words are back in the table. If
there is already a saved copy, both are joined.

The folder in a file name inside the archive is ignored.

For a related-phrase import:

1. Unzip the `.limedb`.
2. Require exactly one inner SQLite database file.
3. Check the file before anything is changed: it is an intact SQLite database and has a `related` table with `pword` and
   `cword`. If not, show an error and change nothing.
4. In one transaction, replace `related` with the rows of the source, by column name. Keep what is from the user:
   - A pair with a learned `score` stays. If the file has it too, the higher `score` wins and `basescore` comes from the file.
   - A pair that the user added stays, also with `score` 0. LIME knows its own pairs from its supplied tables.
5. Reset runtime search/cache state after import.

### Default related phrases on Android

The button "匯入預設字庫" imports the table that comes with LIME. It keeps all present pairs. A supplied table can have
another scale than the one before it, so:

- A pair with a number that LIME supplied gets the new number.
- A pair with a number of the user keeps its place among the pairs of the same `pword` and gets a new number for it. This
  number is never one that LIME supplied for the pair, because otherwise it no longer shows that the user changed it.

`res/raw/related_released.bin` has the numbers of all related tables that LIME releases: the table since 2015 and the
DIME table of LIME 6. Both apps have it, and every import uses it to find the numbers of the user. Before a new table is
published, its numbers must be in this file. Without them, LIME takes the pairs of that table for pairs of the user,
and no import can remove them.

### A new related table for existing users

A database says which supplied table it has: `supplied_version` has a row with `name` `related` and the `version`. Without
it, the table is number 1, from 2015. The DIME table of LIME 6 is number 2. The default `lime.db` has the row too. If its table is newer, the app updates the
database one time, after an app update and also after the restore of an old backup:

- The pairs that LIME supplied and the user never picked go. The pairs of the new table come.
- Learned and added pairs stay, and a pair with a number of the user keeps its place, as above.
- Android builds the new table beside the old one in short steps, so that the keyboard does not wait, and replaces it in
  one transaction (`RelatedUpdate`). It waits for it before it closes the database. An empty table stays empty.
- iOS updates the database of the app in one transaction (`updateSuppliedRelated`) when the app starts. The keyboard then
  takes the table like after an import, and keeps the words that the app does not have yet.
- After a stop in the middle the old table is unchanged, and the next start begins again.
- A supplied pair that the user removed comes back if the new table has it.

### Known limits

- The supplied table has 12 pairs two times, with different numbers. An import leaves one row of each.

## Export Algorithm

For a single input-method export:

1. Create a temporary SQLite database from the blank template.
2. Copy all rows from the source IM table into `custom`, by column name.
3. Copy matching `im` metadata rows into `im`.
4. Zip the temporary database as `<tableName>.db`.
5. Save the ZIP as `.limedb`.

For related export:

1. Create a temporary SQLite database from the related blank template.
2. Copy all rows from `related`, by column name.
3. Zip the temporary database as `related.db`.
4. Save the ZIP as `.limedb`.

## Compatibility Rules

Producers should:

- Use one SQLite database file per `.limedb` ZIP.
- Include a `custom` mapping table for single-IM exports.
- Include an `im` table when the table should carry display/config metadata.
- Avoid depending on the `keyboard` table being imported.
- Preserve the column names listed above. The order of the columns has no meaning.

Consumers should:

- Accept `custom` as the primary mapping table.
- Accept direct table-name import as a compatibility fallback.
- Ignore `_id` as an interchange identity.
- Treat unknown extra tables as optional data.
- Treat unknown extra columns as optional, unless a future migration explicitly requires them.

## Relationship To `.lime` / `.cin`

`.lime` and `.cin` are text table formats. `.limedb` is a zipped SQLite format.

**Known limit:** LIME cannot see that a text file is cut off, if at least one word is left. `.lime` has no mark for its end.
A `.cin` should end with `%chardef end`, but real complete tables exist without this line, so LIME accepts them.

Use `.lime` / `.cin` when a table should be human-readable or editable as text. Use `.limedb` when preserving SQLite fields such as `score`, `basescore`, `code3r`, and related metadata matters.

## Current Implementation References

- Android import/export: `LimeStudio/app/src/main/java/org/limeime/DBServer.java`
- Android table copy logic: `LimeStudio/app/src/main/java/org/limeime/limedb/LimeDB.java`
- iOS import/export: `LimeIME-iOS/Shared/Database/DBServer.swift`
- iOS table copy logic: `LimeIME-iOS/Shared/Database/LimeDB.swift`
