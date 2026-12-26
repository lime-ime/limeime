# The SQLite of lime-core for Java

LIME opens `lime.db` only with these classes, never with `android.database.sqlite`. So the process has one SQLite, the one inside lime-core, and both can have the live file open.

- **Source:** the official [SQLite Android bindings](https://sqlite.org/android), check-in `8ca14b3a1f63`. Their Java code comes from Android.
- **License: Apache License 2.0**, not public domain. Only SQLite itself is in the public domain. The Apache License 2.0 fits the GPL version 3 of LIME. `sqlite_bindings_license.txt` has the notice, and LIME shows it below the license of lime-core.
- **C side:** `src/main/cpp/lime_sqlite_jni.c`, linked into `liblimecore.so`.

Changed for LIME:

- Rows come in one call into Java arrays (`SQLiteWindow`), without `CursorWindow`. A single row can be larger than 2 MB.
- Removed: loadable extensions, SQL functions in Java, `SQLiteQueryBuilder`, statistics of the memory, file descriptors for blobs.
- No limit of the memory and no other mode for threads, because lime-core would get them too.
- `WAL_WITH_ONE_CONNECTION`: lime-core reads and learns while a long transaction of LIME runs. LIME keeps one connection, as before.
- `LOCALIZED` is the binary order, as in the original bindings. Temporary data stay in the memory, as in the SQLite of Android.
