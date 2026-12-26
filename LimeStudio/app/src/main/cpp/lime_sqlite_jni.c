/*
 * Copyright (C) 2011 The Android Open Source Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
/*
 * The C side of org.sqlite.database.sqlite: LIME uses the SQLite inside lime-core, so the process has only one for lime.db.
 *
 * Written for LIME in 2026 after android_database_SQLiteConnection.cpp and android_database_SQLiteCommon.cpp of the official SQLite
 * bindings (https://sqlite.org/android). Differences: C, only the functions that LIME uses, all rows in one call (SQLiteWindow.java),
 * and no global setting that lime-core would get too, such as a limit of the memory or another mode for threads.
 */
#include <jni.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "sqlite3.h"

#define JNI(type, class, name) JNIEXPORT type JNICALL Java_org_sqlite_database_sqlite_##class##_native##name
#define UNUSED(value) (void) (value)

/* As in SQLiteDatabase.java */
#define OPEN_READONLY 0x00000001
#define CREATE_IF_NECESSARY 0x10000000

/* As Android. A writer waits so long for another connection, for example for the learning of lime-core. */
#define BUSY_TIMEOUT_MS 2500

/* About the size of a window of Android. A single row can be larger. */
#define WINDOW_BYTES (2 * 1024 * 1024)

typedef struct {
    sqlite3 *db;
    atomic_bool cancelled;
} Connection;

static Connection *connection_of(jlong pointer) {
    return (Connection *) (intptr_t) pointer;
}

static sqlite3_stmt *statement_of(jlong pointer) {
    return (sqlite3_stmt *) (intptr_t) pointer;
}

/* ---------------------------------------------------------------- Errors */

static const char *exception_of(int code) {
    switch (code & 0xff) {
        case SQLITE_IOERR: return "org/sqlite/database/sqlite/SQLiteDiskIOException";
        case SQLITE_CORRUPT:
        case SQLITE_NOTADB: return "org/sqlite/database/sqlite/SQLiteDatabaseCorruptException";
        case SQLITE_CONSTRAINT: return "org/sqlite/database/sqlite/SQLiteConstraintException";
        case SQLITE_ABORT: return "org/sqlite/database/sqlite/SQLiteAbortException";
        case SQLITE_DONE: return "org/sqlite/database/sqlite/SQLiteDoneException";
        case SQLITE_FULL: return "org/sqlite/database/sqlite/SQLiteFullException";
        case SQLITE_MISUSE: return "org/sqlite/database/sqlite/SQLiteMisuseException";
        case SQLITE_PERM: return "org/sqlite/database/sqlite/SQLiteAccessPermException";
        case SQLITE_BUSY: return "org/sqlite/database/sqlite/SQLiteDatabaseLockedException";
        case SQLITE_LOCKED: return "org/sqlite/database/sqlite/SQLiteTableLockedException";
        case SQLITE_READONLY: return "org/sqlite/database/sqlite/SQLiteReadOnlyDatabaseException";
        case SQLITE_CANTOPEN: return "org/sqlite/database/sqlite/SQLiteCantOpenDatabaseException";
        case SQLITE_TOOBIG: return "org/sqlite/database/sqlite/SQLiteBlobTooBigException";
        case SQLITE_RANGE: return "org/sqlite/database/sqlite/SQLiteBindOrColumnIndexOutOfRangeException";
        case SQLITE_NOMEM: return "org/sqlite/database/sqlite/SQLiteOutOfMemoryException";
        case SQLITE_MISMATCH: return "org/sqlite/database/sqlite/SQLiteDatatypeMismatchException";
        case SQLITE_INTERRUPT: return "android/os/OperationCanceledException";
        default: return "org/sqlite/database/sqlite/SQLiteException";
    }
}

/* All these exceptions have a constructor with one string. ThrowNew does not take all characters of UTF-8, and a String does. */
static void throw_text(JNIEnv *env, const char *type, const char *text) {
    if ((*env)->ExceptionCheck(env)) return;
    jsize size = text ? (jsize) strlen(text) : 0;
    jclass string = (*env)->FindClass(env, "java/lang/String");
    jmethodID decode = string ? (*env)->GetMethodID(env, string, "<init>", "([BLjava/lang/String;)V") : NULL;
    jbyteArray bytes = decode ? (*env)->NewByteArray(env, size) : NULL;
    jstring charset = bytes ? (*env)->NewStringUTF(env, "UTF-8") : NULL;
    if (!charset) return; /* An exception waits. */
    (*env)->SetByteArrayRegion(env, bytes, 0, size, (const jbyte *) text);
    jstring message = (*env)->NewObject(env, string, decode, bytes, charset);
    jclass class = message ? (*env)->FindClass(env, type) : NULL;
    jmethodID make = class ? (*env)->GetMethodID(env, class, "<init>", "(Ljava/lang/String;)V") : NULL;
    jobject exception = make ? (*env)->NewObject(env, class, make, message) : NULL;
    if (exception) (*env)->Throw(env, exception);
}

static void throw_code(JNIEnv *env, int code, const char *reason, const char *more) {
    if ((code & 0xff) == SQLITE_DONE) {
        throw_text(env, exception_of(code), more);
        return;
    }
    char *text = sqlite3_mprintf("%s (code %d)%s%s", reason, code, more ? ": " : "", more ? more : "");
    throw_text(env, exception_of(code), text);
    sqlite3_free(text);
}

static void throw_last(JNIEnv *env, sqlite3 *db, const char *more) {
    throw_code(env, sqlite3_extended_errcode(db), sqlite3_errmsg(db), more);
}

/* ---------------------------------------------------------------- SQLiteConnection.java: the connection */

/* LOCALIZED is an order of Android. As in the official bindings, it is the binary one here. */
static int compare_bytes(void *context, int first_size, const void *first, int second_size, const void *second) {
    UNUSED(context);
    int result = memcmp(first, second, (size_t) (first_size < second_size ? first_size : second_size));
    return result ? result : first_size - second_size;
}

JNI(jlong, SQLiteConnection, Open)(JNIEnv *env, jclass type, jstring path, jint flags) {
    UNUSED(type);
    int mode = flags & CREATE_IF_NECESSARY ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
               : flags & OPEN_READONLY ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE;
    const char *name = (*env)->GetStringUTFChars(env, path, NULL);
    if (!name) return 0;
    sqlite3 *db = NULL;
    int code = sqlite3_open_v2(name, &db, mode, NULL);
    (*env)->ReleaseStringUTFChars(env, path, name);
    Connection *connection = NULL;
    if (code != SQLITE_OK) {
        throw_code(env, db ? sqlite3_extended_errcode(db) : code, "Could not open the database", NULL);
    } else if ((mode & SQLITE_OPEN_READWRITE) && sqlite3_db_readonly(db, NULL) == 1) {
        throw_code(env, SQLITE_READONLY, "Could not open the database in read/write mode", NULL);
    } else if (sqlite3_busy_timeout(db, BUSY_TIMEOUT_MS) != SQLITE_OK
               || sqlite3_create_collation(db, "localized", SQLITE_UTF8, NULL, compare_bytes) != SQLITE_OK
               /* An app has no folder that SQLite finds for its temporary files. The SQLite of Android has this setting inside. */
               || sqlite3_exec(db, "PRAGMA temp_store=MEMORY", NULL, NULL, NULL) != SQLITE_OK) {
        throw_last(env, db, "Could not prepare the connection");
    } else if (!(connection = calloc(1, sizeof *connection))) {
        throw_code(env, SQLITE_NOMEM, "out of memory", NULL);
    } else {
        connection->db = db;
        return (jlong) (intptr_t) connection;
    }
    sqlite3_close(db);
    return 0;
}

JNI(void, SQLiteConnection, Close)(JNIEnv *env, jclass type, jlong pointer) {
    UNUSED(type);
    Connection *connection = connection_of(pointer);
    if (!connection) return;
    if (sqlite3_close(connection->db) != SQLITE_OK) {
        throw_last(env, connection->db, "Could not close the database");
        return;
    }
    free(connection);
}

JNI(jint, SQLiteConnection, GetDbLookaside)(JNIEnv *env, jclass type, jlong pointer) {
    UNUSED(env), UNUSED(type);
    int now = -1, most = 0;
    sqlite3_db_status(connection_of(pointer)->db, SQLITE_DBSTATUS_LOOKASIDE_USED, &now, &most, 0);
    return now;
}

static int on_progress(void *context) {
    return atomic_load(&((Connection *) context)->cancelled);
}

JNI(void, SQLiteConnection, Cancel)(JNIEnv *env, jclass type, jlong pointer) {
    UNUSED(env), UNUSED(type);
    atomic_store(&connection_of(pointer)->cancelled, 1);
}

JNI(void, SQLiteConnection, ResetCancel)(JNIEnv *env, jclass type, jlong pointer, jboolean can_cancel) {
    UNUSED(env), UNUSED(type);
    Connection *connection = connection_of(pointer);
    atomic_store(&connection->cancelled, 0);
    if (can_cancel) sqlite3_progress_handler(connection->db, 4, on_progress, connection);
    else sqlite3_progress_handler(connection->db, 0, NULL, NULL);
}

/* ---------------------------------------------------------------- SQLiteConnection.java: the statements */

JNI(jlong, SQLiteConnection, PrepareStatement)(JNIEnv *env, jclass type, jlong pointer, jstring sql) {
    UNUSED(type);
    sqlite3 *db = connection_of(pointer)->db;
    jsize length = (*env)->GetStringLength(env, sql);
    /* No critical section: SQLite can wait here for another connection. */
    const jchar *units = (*env)->GetStringChars(env, sql, NULL);
    if (!units) return 0;
    sqlite3_stmt *statement = NULL;
    int code = sqlite3_prepare16_v2(db, units, length * (int) sizeof(jchar), &statement, NULL);
    (*env)->ReleaseStringChars(env, sql, units);
    if (code == SQLITE_OK) return (jlong) (intptr_t) statement;
    const char *text = (*env)->GetStringUTFChars(env, sql, NULL);
    char *more = text ? sqlite3_mprintf(", while compiling: %s", text) : NULL;
    if (text) (*env)->ReleaseStringUTFChars(env, sql, text);
    throw_last(env, db, more);
    sqlite3_free(more);
    return 0;
}

JNI(void, SQLiteConnection, FinalizeStatement)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(env), UNUSED(type), UNUSED(pointer);
    /* Its result is an error of the last step, which Java has already. */
    sqlite3_finalize(statement_of(statement));
}

JNI(jint, SQLiteConnection, GetParameterCount)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(env), UNUSED(type), UNUSED(pointer);
    return sqlite3_bind_parameter_count(statement_of(statement));
}

JNI(jboolean, SQLiteConnection, IsReadOnly)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(env), UNUSED(type), UNUSED(pointer);
    return sqlite3_stmt_readonly(statement_of(statement)) != 0;
}

JNI(jint, SQLiteConnection, GetColumnCount)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(env), UNUSED(type), UNUSED(pointer);
    return sqlite3_column_count(statement_of(statement));
}

JNI(jstring, SQLiteConnection, GetColumnName)(JNIEnv *env, jclass type, jlong pointer, jlong statement, jint column) {
    UNUSED(type), UNUSED(pointer);
    const jchar *name = sqlite3_column_name16(statement_of(statement), column);
    if (!name) return NULL;
    jsize length = 0;
    while (name[length]) length++;
    return (*env)->NewString(env, name, length);
}

static void check_bind(JNIEnv *env, jlong pointer, int code) {
    if (code != SQLITE_OK) throw_last(env, connection_of(pointer)->db, NULL);
}

JNI(void, SQLiteConnection, BindNull)(JNIEnv *env, jclass type, jlong pointer, jlong statement, jint index) {
    UNUSED(type);
    check_bind(env, pointer, sqlite3_bind_null(statement_of(statement), index));
}

JNI(void, SQLiteConnection, BindLong)(JNIEnv *env, jclass type, jlong pointer, jlong statement, jint index, jlong value) {
    UNUSED(type);
    check_bind(env, pointer, sqlite3_bind_int64(statement_of(statement), index, value));
}

JNI(void, SQLiteConnection, BindDouble)(JNIEnv *env, jclass type, jlong pointer, jlong statement, jint index, jdouble value) {
    UNUSED(type);
    check_bind(env, pointer, sqlite3_bind_double(statement_of(statement), index, value));
}

JNI(void, SQLiteConnection, BindString)(JNIEnv *env, jclass type, jlong pointer, jlong statement, jint index, jstring value) {
    UNUSED(type);
    jsize length = (*env)->GetStringLength(env, value);
    const jchar *units = (*env)->GetStringChars(env, value, NULL);
    if (!units) return;
    int code = sqlite3_bind_text16(statement_of(statement), index, units, length * (int) sizeof(jchar), SQLITE_TRANSIENT);
    (*env)->ReleaseStringChars(env, value, units);
    check_bind(env, pointer, code);
}

JNI(void, SQLiteConnection, BindBlob)(JNIEnv *env, jclass type, jlong pointer, jlong statement, jint index, jbyteArray value) {
    UNUSED(type);
    jsize length = (*env)->GetArrayLength(env, value);
    if (!length) { /* Not NULL */
        check_bind(env, pointer, sqlite3_bind_zeroblob(statement_of(statement), index, 0));
        return;
    }
    jbyte *bytes = (*env)->GetByteArrayElements(env, value, NULL);
    if (!bytes) return;
    int code = sqlite3_bind_blob(statement_of(statement), index, bytes, length, SQLITE_TRANSIENT);
    (*env)->ReleaseByteArrayElements(env, value, bytes, JNI_ABORT);
    check_bind(env, pointer, code);
}

JNI(void, SQLiteConnection, ResetStatementAndClearBindings)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(type);
    int code = sqlite3_reset(statement_of(statement));
    if (code == SQLITE_OK) code = sqlite3_clear_bindings(statement_of(statement));
    check_bind(env, pointer, code);
}

/* ---------------------------------------------------------------- SQLiteConnection.java: the work */

/* Rows are not an error, for example those of a PRAGMA. */
static int run(JNIEnv *env, jlong pointer, jlong statement) {
    int code;
    while ((code = sqlite3_step(statement_of(statement))) == SQLITE_ROW) { }
    if (code != SQLITE_DONE) throw_last(env, connection_of(pointer)->db, NULL);
    return code == SQLITE_DONE;
}

JNI(void, SQLiteConnection, Execute)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(type);
    run(env, pointer, statement);
}

JNI(jint, SQLiteConnection, ExecuteForChangedRowCount)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(type);
    return run(env, pointer, statement) ? sqlite3_changes(connection_of(pointer)->db) : -1;
}

JNI(jlong, SQLiteConnection, ExecuteForLastInsertedRowId)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(type);
    sqlite3 *db = connection_of(pointer)->db;
    return run(env, pointer, statement) && sqlite3_changes(db) > 0 ? sqlite3_last_insert_rowid(db) : -1;
}

/* No row is an error too: SQLiteDoneException. */
static int first_row(JNIEnv *env, jlong pointer, jlong statement) {
    int code = sqlite3_step(statement_of(statement));
    if (code != SQLITE_ROW) throw_last(env, connection_of(pointer)->db, NULL);
    return code == SQLITE_ROW && sqlite3_column_count(statement_of(statement)) >= 1;
}

JNI(jlong, SQLiteConnection, ExecuteForLong)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(type);
    return first_row(env, pointer, statement) ? sqlite3_column_int64(statement_of(statement), 0) : -1;
}

JNI(jstring, SQLiteConnection, ExecuteForString)(JNIEnv *env, jclass type, jlong pointer, jlong statement) {
    UNUSED(type);
    if (!first_row(env, pointer, statement)) return NULL;
    const jchar *text = sqlite3_column_text16(statement_of(statement), 0);
    return text ? (*env)->NewString(env, text, sqlite3_column_bytes16(statement_of(statement), 0) / (jsize) sizeof(jchar)) : NULL;
}

/* ---------------------------------------------------------------- The rows of a result: SQLiteWindow.java */

typedef struct {
    jbyte *types;
    jlong *values;
    jbyte *bytes;
    size_t cells, cell_room, size, room;
    int columns;
    jint rows;
} Window;

/* Android's Cursor.FIELD_TYPE_... */
enum { TYPE_NULL, TYPE_INTEGER, TYPE_FLOAT, TYPE_STRING, TYPE_BLOB };

static int more_cells(Window *window) {
    size_t needed = window->cells + (size_t) window->columns;
    if (needed <= window->cell_room) return 1;
    size_t room = needed > window->cell_room * 2 ? needed : window->cell_room * 2;
    jbyte *types = realloc(window->types, room);
    if (types) window->types = types;
    jlong *values = realloc(window->values, room * sizeof *values);
    if (values) window->values = values;
    if (!types || !values) return 0;
    window->cell_room = room;
    return 1;
}

static int add_bytes(Window *window, const void *data, size_t size) {
    size_t needed = window->size + size;
    if (needed > INT_MAX) return 0;
    if (needed > window->room) {
        size_t room = needed > window->room * 2 ? needed : window->room * 2;
        jbyte *bytes = realloc(window->bytes, room);
        if (!bytes) return 0;
        window->bytes = bytes;
        window->room = room;
    }
    if (size) memcpy(window->bytes + window->size, data, size);
    window->size = needed;
    return 1;
}

/* A code of SQLite, or SQLITE_FULL if the row has no place beside the others. Then the window is as before. */
static int add_row(Window *window, sqlite3_stmt *statement) {
    size_t cells = window->cells, size = window->size;
    if (!more_cells(window)) return SQLITE_NOMEM;
    for (int i = 0; i < window->columns; i++) {
        jbyte type = TYPE_NULL;
        jlong value = 0;
        switch (sqlite3_column_type(statement, i)) {
            case SQLITE_INTEGER:
                type = TYPE_INTEGER;
                value = sqlite3_column_int64(statement, i);
                break;
            case SQLITE_FLOAT: {
                double number = sqlite3_column_double(statement, i);
                type = TYPE_FLOAT;
                memcpy(&value, &number, sizeof value);
                break;
            }
            case SQLITE_TEXT:
            case SQLITE_BLOB: {
                type = sqlite3_column_type(statement, i) == SQLITE_TEXT ? TYPE_STRING : TYPE_BLOB;
                const void *data = type == TYPE_STRING ? (const void *) sqlite3_column_text(statement, i) : sqlite3_column_blob(statement, i);
                size_t length = (size_t) sqlite3_column_bytes(statement, i);
                value = (jlong) ((uint64_t) window->size << 32 | length);
                if ((!data && length) || !add_bytes(window, data, length)) return SQLITE_NOMEM;
                break;
            }
            default: break;
        }
        window->types[window->cells] = type;
        window->values[window->cells++] = value;
    }
    if (window->rows > 0 && window->size + window->cells * (sizeof(jlong) + 1) > WINDOW_BYTES) {
        window->cells = cells;
        window->size = size;
        return SQLITE_FULL;
    }
    window->rows++;
    return SQLITE_OK;
}

static void give_window(JNIEnv *env, jobject target, const Window *window) {
    jclass type = (*env)->GetObjectClass(env, target);
    jfieldID types_field = (*env)->GetFieldID(env, type, "mTypes", "[B");
    jfieldID values_field = types_field ? (*env)->GetFieldID(env, type, "mValues", "[J") : NULL;
    jfieldID bytes_field = values_field ? (*env)->GetFieldID(env, type, "mBytes", "[B") : NULL;
    jfieldID rows_field = bytes_field ? (*env)->GetFieldID(env, type, "mRows", "I") : NULL;
    jfieldID columns_field = rows_field ? (*env)->GetFieldID(env, type, "mColumns", "I") : NULL;
    jbyteArray types = columns_field ? (*env)->NewByteArray(env, (jsize) window->cells) : NULL;
    jlongArray values = types ? (*env)->NewLongArray(env, (jsize) window->cells) : NULL;
    jbyteArray bytes = values ? (*env)->NewByteArray(env, (jsize) window->size) : NULL;
    if (!bytes) return; /* An exception waits. */
    if (window->cells) {
        (*env)->SetByteArrayRegion(env, types, 0, (jsize) window->cells, window->types);
        (*env)->SetLongArrayRegion(env, values, 0, (jsize) window->cells, window->values);
    }
    if (window->size) (*env)->SetByteArrayRegion(env, bytes, 0, (jsize) window->size, window->bytes);
    (*env)->SetObjectField(env, target, types_field, types);
    (*env)->SetObjectField(env, target, values_field, values);
    (*env)->SetObjectField(env, target, bytes_field, bytes);
    (*env)->SetIntField(env, target, rows_field, window->rows);
    (*env)->SetIntField(env, target, columns_field, window->columns);
}

/*
 * Brings the rows from `start`, as many as have place. The row `required` is always there: if it has no place after the others, the
 * window begins with it. The result has the first row of the window in the upper 32 bits. The lower ones have the number of all rows,
 * or without `count_all`, the number of rows that SQLite gave until the window was full.
 */
JNI(jlong, SQLiteConnection, ExecuteForCursorWindow)(JNIEnv *env, jclass type, jlong pointer, jlong statement_pointer, jobject target,
                                                     jint start, jint required, jboolean count_all) {
    UNUSED(type);
    sqlite3_stmt *statement = statement_of(statement_pointer);
    Window window = {.columns = sqlite3_column_count(statement)};
    jint count = 0, first = start;
    int full = 0, problem = SQLITE_OK;
    while (problem == SQLITE_OK && sqlite3_step(statement) == SQLITE_ROW) {
        /* A changed table can give another number of columns with the first row. */
        if (count == 0) window.columns = sqlite3_column_count(statement);
        if (count >= first && !full) {
            problem = add_row(&window, statement);
            if (problem == SQLITE_FULL) {
                problem = SQLITE_OK;
                if (count <= required) {
                    window.cells = window.size = 0;
                    window.rows = 0;
                    first = count;
                    problem = add_row(&window, statement);
                } else {
                    full = 1;
                    if (!count_all) break;
                }
            }
        }
        if (count == INT_MAX) problem = SQLITE_TOOBIG;
        count++;
    }
    int code = sqlite3_reset(statement);
    if (problem != SQLITE_OK) throw_code(env, problem, "The result is too large for the memory", NULL);
    else if (code != SQLITE_OK) throw_last(env, connection_of(pointer)->db, NULL);
    else give_window(env, target, &window);
    free(window.types);
    free(window.values);
    free(window.bytes);
    return (jlong) ((uint64_t) (uint32_t) first << 32 | (uint32_t) count);
}

JNI(jstring, SQLiteWindow, Format)(JNIEnv *env, jclass type, jdouble value) {
    UNUSED(type);
    char text[32];
    snprintf(text, sizeof text, "%g", value);
    return (*env)->NewStringUTF(env, text);
}

JNI(jlong, SQLiteWindow, Long)(JNIEnv *env, jclass type, jstring text) {
    UNUSED(type);
    const char *digits = (*env)->GetStringUTFChars(env, text, NULL);
    if (!digits) return 0;
    jlong value = strtoll(digits, NULL, 0);
    (*env)->ReleaseStringUTFChars(env, text, digits);
    return value;
}

JNI(jdouble, SQLiteWindow, Double)(JNIEnv *env, jclass type, jstring text) {
    UNUSED(type);
    const char *digits = (*env)->GetStringUTFChars(env, text, NULL);
    if (!digits) return 0;
    jdouble value = strtod(digits, NULL);
    (*env)->ReleaseStringUTFChars(env, text, digits);
    return value;
}
