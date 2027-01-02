/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

/*
 * The border between the package org.limeime.core and lime-core.
 * scripts/build_lime_core.py links it with lime-core into liblimecore.so.
 * Text is a byte array with UTF-8. The strings of JNI change characters such as U+20BB7.
 */
#include <jni.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "lime_core_check.h"
#ifdef __ANDROID__
#include <android/log.h>
#endif
#include "lime_emoji.h"
#include "lime_files.h"
#include "lime_ld.h"
#include "lime_learn.h"
#include "lime_next.h"
#include "lime_pairs.h"
#include "lime_phrases.h"
#include "lime_text.h"

#define MAX_PATHS 4

typedef struct {
    JNIEnv *env;
    jobject call;
    jmethodID progress;
    jmethodID line;
} Host;

/* lime-core calls back in the thread of the call, so the JNIEnv is valid. */
static int32_t on_progress(void *context, int32_t phase, uint64_t done, uint64_t total) {
    Host *host = context;
    JNIEnv *env = host->env;
    /* After an exception, no more Java code may run. The work stops, and Java then throws. */
    if ((*env)->ExceptionCheck(env)) return 1;
    jboolean go_on = (*env)->CallBooleanMethod(env, host->call, host->progress, (jint) phase, (jlong) done, (jlong) total);
    return (*env)->ExceptionCheck(env) || !go_on;
}

static jbyteArray bytes(JNIEnv *env, LimeUtf8 text) {
    jbyteArray array = (*env)->NewByteArray(env, (jsize) text.size);
    if (array && text.size) (*env)->SetByteArrayRegion(env, array, 0, (jsize) text.size, (const jbyte *) text.data);
    return array;
}

static void on_line(void *context, int32_t part, int32_t status, LimeUtf8 name, uint64_t added, uint64_t changed,
                    uint64_t skipped, LimeUtf8 detail) {
    Host *host = context;
    JNIEnv *env = host->env;
    if ((*env)->ExceptionCheck(env)) return;
    jbyteArray name_bytes = bytes(env, name);
    jbyteArray detail_bytes = name_bytes ? bytes(env, detail) : NULL;
    if (detail_bytes) {
        (*env)->CallVoidMethod(env, host->call, host->line, (jint) part, (jint) status, name_bytes, (jlong) added,
                               (jlong) changed, (jlong) skipped, detail_bytes);
    }
    /* One call can have many lines, and JNI has only a small number of local references. */
    if (detail_bytes) (*env)->DeleteLocalRef(env, detail_bytes);
    if (name_bytes) (*env)->DeleteLocalRef(env, name_bytes);
}

/* The numbers of LimeCore.java. */
static LimeResult start(jint function, const LimeUtf8 *path, Host *host) {
    switch (function) {
        case 1: return lime_merge_files(path[0], path[1], path[2], on_progress, on_line, host);
        case 4: return lime_package_write(path[0], path[1], path[2], on_progress, on_line, host);
        case 5: return lime_learning_update(path[0], on_progress, on_line, host);
        case 6: return lime_learning_settle(path[0]);
        case 7: return lime_learning_restored(path[0], path[1]);
        case 8: return lime_model_renew_with(path[0], path[1], LIME_RENEW_WITHOUT_RELATED, on_progress, on_line, host);
        default: return (LimeResult) {LIME_ARGUMENT, 0};
    }
}

/* The result has the code in the upper 32 bits and the code of SQLite in the lower ones. */
static jlong both(LimeResult result) {
    return (jlong) (((uint64_t) (uint32_t) result.code << 32) | (uint32_t) result.sqlite);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeCore_run(JNIEnv *env, jclass type, jint function, jobjectArray paths, jobject call) {
    (void) type;
    LimeUtf8 path[MAX_PATHS] = {{0}};
    jbyteArray array[MAX_PATHS] = {0};
    LimeResult result = {LIME_ARGUMENT, 0};
    jclass call_type = (*env)->GetObjectClass(env, call);
    Host host = {env, call, NULL, NULL};
    host.progress = (*env)->GetMethodID(env, call_type, "progress", "(IJJ)Z");
    if (host.progress) host.line = (*env)->GetMethodID(env, call_type, "line", "(II[BJJJ[B)V");
    jsize count = (*env)->GetArrayLength(env, paths);
    if (!host.line || count > MAX_PATHS) return (jlong) LIME_ARGUMENT << 32;

    int ready = 1;
    for (jsize i = 0; i < count && ready; i++) {
        array[i] = (*env)->GetObjectArrayElement(env, paths, i);
        if (!array[i]) continue; /* A path that is not given has the size 0. */
        path[i].size = (size_t) (*env)->GetArrayLength(env, array[i]);
        path[i].data = (const char *) (*env)->GetByteArrayElements(env, array[i], NULL);
        ready = path[i].data != NULL;
    }
    if (ready) result = start(function, path, &host);
    for (jsize i = 0; i < count; i++) {
        /* This function is permitted while an exception waits. */
        if (path[i].data) (*env)->ReleaseByteArrayElements(env, array[i], (jbyte *) path[i].data, JNI_ABORT);
    }
    return both(result);
}

JNIEXPORT jint JNICALL
JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void) vm, (void) reserved;
    /* Without the library, LIME has no database either. So with another version it does not start, and no data can be damaged. */
    if (!lime_core_check() || lime_core_version() != LIME_CORE_VERSION) {
#ifdef __ANDROID__
        __android_log_print(ANDROID_LOG_ERROR, "LimeCore", "lime-core has the version %d, and LIME needs %d", lime_core_version(), LIME_CORE_VERSION);
#endif
        return JNI_ERR;
    }
    return JNI_VERSION_1_6;
}

/* ---------------------------------------------------------------- The search: LimeLd.java */

static LimeLd *session_of(jlong handle) {
    return (LimeLd *) (intptr_t) handle;
}

/* 0 if the memory is not enough. Then an exception waits. */
static int take_text(JNIEnv *env, jbyteArray array, LimeUtf8 *text) {
    text->data = (const char *) (*env)->GetByteArrayElements(env, array, NULL);
    text->size = text->data ? (size_t) (*env)->GetArrayLength(env, array) : 0;
    return text->data != NULL;
}

static void give_back(JNIEnv *env, jbyteArray array, LimeUtf8 text) {
    if (text.data) (*env)->ReleaseByteArrayElements(env, array, (jbyte *) text.data, JNI_ABORT);
}

/* numbers: keyboard, build, quick, sort, near. handle[0] gets the session. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_open(JNIEnv *env, jclass type, jbyteArray database, jbyteArray table, jintArray numbers, jlongArray handle) {
    (void) type;
    LimeResult result = {LIME_INTERNAL, 0};
    LimeUtf8 path = {0}, name = {0};
    LimeLd *session = NULL;
    jint number[5];
    (*env)->GetIntArrayRegion(env, numbers, 0, 5, number);
    if (!(*env)->ExceptionCheck(env) && take_text(env, database, &path) && take_text(env, table, &name)) {
        LimeLdTable options = {.database = path, .table = name, .keyboard = number[0], .build = number[1], .quick = number[2],
                               .sort = number[3], .near_codes = number[4]};
        result = lime_ld_open_table(&options, &session);
        /* Without 智慧組詞, the list has only rows of the table. With sort, the picks of the user move them. */
        if (result.code == LIME_OK && !options.build) {
            result = lime_ld_rows_only(session, 1);
            if (result.code != LIME_OK) {
                lime_ld_close(session, NULL);
                session = NULL;
            }
        }
    }
    give_back(env, table, name);
    give_back(env, database, path);
    if (session) {
        jlong value = (jlong) (intptr_t) session;
        (*env)->SetLongArrayRegion(env, handle, 0, 1, &value);
    }
    return both(result);
}

/* The most results of a list. It never waits. */
JNIEXPORT void JNICALL
Java_org_limeime_core_LimeLd_limit(JNIEnv *env, jclass type, jlong handle, jint most) {
    (void) env, (void) type;
    lime_ld_limit(session_of(handle), most);
}

/* One of LIME_LD_QUICK_... It never waits. */
JNIEXPORT jint JNICALL
Java_org_limeime_core_LimeLd_quick(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    int32_t state = LIME_LD_QUICK_OFF;
    lime_ld_quick(session_of(handle), &state);
    return state;
}

typedef struct {
    JNIEnv *env;
    jbyteArray list;
} Found;

/* Each result: the bytes of the text (2), the keys (2), the sources (1), the flags (1), the number of cuts (1), the bytes of
 * the code (2), the cuts (1 each), the text, and the code. Big-endian, as in Java. */
static void on_visit(void *context, const LimeLdResult *results, size_t count) {
    Found *found = context;
    size_t size = 0;
    for (size_t i = 0; i < count; i++) {
        if (results[i].text.size > UINT16_MAX || results[i].keys < 0 || results[i].keys > UINT16_MAX) return;
        if (results[i].cut_count > UINT8_MAX || results[i].code.size > UINT16_MAX) return;
        size += 9 + results[i].cut_count + results[i].text.size + results[i].code.size;
    }
    unsigned char *list = size <= INT_MAX ? malloc(size + 1) : NULL;
    if (!list) return;
    unsigned char *next = list;
    for (size_t i = 0; i < count; i++) {
        const LimeLdResult *result = &results[i];
        *next++ = (unsigned char) (result->text.size >> 8);
        *next++ = (unsigned char) result->text.size;
        *next++ = (unsigned char) (result->keys >> 8);
        *next++ = (unsigned char) result->keys;
        *next++ = (unsigned char) result->source;
        *next++ = (unsigned char) result->flags;
        *next++ = (unsigned char) result->cut_count;
        *next++ = (unsigned char) (result->code.size >> 8);
        *next++ = (unsigned char) result->code.size;
        /* Only the first 200 keys have an effect, so each number is small enough. */
        for (size_t cut = 0; cut < result->cut_count; cut++) *next++ = (unsigned char) result->cuts[cut];
        if (result->text.size) memcpy(next, result->text.data, result->text.size);
        next += result->text.size;
        if (result->code.size) memcpy(next, result->code.data, result->code.size);
        next += result->code.size;
    }
    found->list = (*found->env)->NewByteArray(found->env, (jsize) size);
    if (found->list) (*found->env)->SetByteArrayRegion(found->env, found->list, 0, (jsize) size, (const jbyte *) list);
    free(list);
}

/* The typing session. LimeLd.java gives each key and each pick in the order of the user. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_key(JNIEnv *env, jclass type, jlong handle, jbyteArray keys) {
    (void) type;
    jbyte *text = (*env)->GetByteArrayElements(env, keys, NULL);
    if (!text) return (jlong) LIME_INTERNAL << 32;
    LimeUtf8 typed = {(const char *) text, (size_t) (*env)->GetArrayLength(env, keys)};
    LimeResult result = lime_ld_key(session_of(handle), typed, NULL);
    (*env)->ReleaseByteArrayElements(env, keys, text, JNI_ABORT);
    return both(result);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_backspace(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    return both(lime_ld_backspace(session_of(handle), NULL));
}

typedef struct {
    Found found;
    uint64_t revision;
    jobjectArray list;
    jlongArray number;
    jobject show;
    jmethodID run;
} Shown;

static void on_show(void *context, const LimeLdResult *results, size_t count) {
    Shown *shown = context;
    JNIEnv *env = shown->found.env;
    on_visit(&shown->found, results, count);
    if ((*env)->ExceptionCheck(env)) return;
    jlong value = (jlong) shown->revision; /* lime-core writes it before the callback. */
    (*env)->SetLongArrayRegion(env, shown->number, 0, 1, &value);
    if (shown->found.list) (*env)->SetObjectArrayElement(env, shown->list, 0, shown->found.list);
    (*env)->CallVoidMethod(env, shown->show, shown->run);
}

/* list[0] gets the results and revision[0] their number. Then `show` runs, before the return: lime-core can have more work for the learning. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_results(JNIEnv *env, jclass type, jlong handle, jobjectArray list, jlongArray revision, jobject show) {
    (void) type;
    jclass runnable = (*env)->FindClass(env, "java/lang/Runnable");
    Shown shown = {{env, NULL}, 0, list, revision, show, runnable ? (*env)->GetMethodID(env, runnable, "run", "()V") : NULL};
    if (!shown.run) return (jlong) LIME_INTERNAL << 32;
    return both(lime_ld_results(session_of(handle), on_show, &shown, &shown.revision));
}

/* edit gets the action and the number of keys. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_pick(JNIEnv *env, jclass type, jlong handle, jlong revision, jint place, jlongArray edit) {
    (void) type;
    LimeLdEdit found = {0};
    LimeResult result = lime_ld_pick(session_of(handle), (uint64_t) revision, (size_t) place, &found);
    jlong values[2] = {(jlong) found.action, found.keys};
    (*env)->SetLongArrayRegion(env, edit, 0, 2, values);
    return both(result);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_confirm(JNIEnv *env, jclass type, jlong handle, jlong action, jboolean applied) {
    (void) env, (void) type;
    return both(lime_ld_confirm(session_of(handle), (uint64_t) action, applied ? 1 : 0, NULL));
}

/* values gets the batch, and the number of phrases that the session lost. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_finish(JNIEnv *env, jclass type, jlong handle, jint options, jlongArray values) {
    (void) type;
    LimeLearnBatch *batch = NULL;
    size_t dropped = 0;
    LimeResult result = lime_ld_finish(session_of(handle), options, &batch, &dropped);
    jlong both_values[2] = {(jlong) (intptr_t) batch, (jlong) dropped};
    (*env)->SetLongArrayRegion(env, values, 0, 2, both_values);
    return both(result);
}

/* list[0] gets the results. After LIME_OK it is null only if the memory was not enough. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLd_search(JNIEnv *env, jclass type, jlong handle, jbyteArray keys, jobjectArray list) {
    (void) type;
    Found found = {env, NULL};
    jbyte *text = (*env)->GetByteArrayElements(env, keys, NULL);
    if (!text) return (jlong) LIME_INTERNAL << 32;
    LimeUtf8 typed = {(const char *) text, (size_t) (*env)->GetArrayLength(env, keys)};
    LimeResult result = lime_ld_search(session_of(handle), typed, on_visit, &found);
    (*env)->ReleaseByteArrayElements(env, keys, text, JNI_ABORT);
    if (found.list) (*env)->SetObjectArrayElement(env, list, 0, found.list);
    return both(result);
}

JNIEXPORT void JNICALL
Java_org_limeime_core_LimeLd_cancel(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    lime_ld_cancel(session_of(handle));
}

JNIEXPORT void JNICALL
Java_org_limeime_core_LimeLd_tableChanged(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    lime_ld_table_changed(session_of(handle), 1, 1); /* The lengths have no effect on a session of lime_ld_open_table. */
}

JNIEXPORT void JNICALL
Java_org_limeime_core_LimeLd_endInput(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    lime_ld_end_input(session_of(handle));
}

JNIEXPORT void JNICALL
Java_org_limeime_core_LimeLd_close(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    lime_ld_close(session_of(handle), NULL);
}

/* ---------------------------------------------------------------- The learning: LimeLearn.java */

static LimeLearnBatch *batch_of(jlong handle) {
    return (LimeLearnBatch *) (intptr_t) handle;
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLearn_open(JNIEnv *env, jclass type, jbyteArray database, jint options, jlongArray handle) {
    (void) type;
    LimeUtf8 path;
    LimeLearnBatch *batch = NULL;
    if (!take_text(env, database, &path)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_learn_batch(path, options, &batch);
    give_back(env, database, path);
    if (batch) {
        jlong value = (jlong) (intptr_t) batch;
        (*env)->SetLongArrayRegion(env, handle, 0, 1, &value);
    }
    return both(result);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLearn_phrase(JNIEnv *env, jclass type, jlong handle, jbyteArray phrase, jboolean picked) {
    (void) type;
    LimeUtf8 text;
    if (!take_text(env, phrase, &text)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_learn_phrase(batch_of(handle), text, picked ? 1 : 0);
    give_back(env, phrase, text);
    return both(result);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLearn_pair(JNIEnv *env, jclass type, jlong handle, jbyteArray first, jbyteArray second) {
    (void) type;
    LimeResult result = {LIME_INTERNAL, 0};
    LimeUtf8 one = {0}, two = {0};
    if (take_text(env, first, &one) && take_text(env, second, &two)) result = lime_learn_pair(batch_of(handle), one, two);
    give_back(env, second, two);
    give_back(env, first, one);
    return both(result);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLearn_place(JNIEnv *env, jclass type, jlong handle, jbyteArray table, jbyteArray code, jbyteArray word,
                                      jboolean all) {
    (void) type;
    LimeResult result = {LIME_INTERNAL, 0};
    LimeUtf8 name = {0}, keys = {0}, text = {0};
    if (take_text(env, table, &name) && take_text(env, code, &keys) && take_text(env, word, &text)) {
        result = all ? lime_learn_word(batch_of(handle), name, keys, text) : lime_learn_place(batch_of(handle), name, keys, text);
    }
    give_back(env, word, text);
    give_back(env, code, keys);
    give_back(env, table, name);
    return both(result);
}

/* Android has one database, so no use waits for another one. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLearn_apply(JNIEnv *env, jclass type, jbyteArray database, jlong handle) {
    (void) type;
    LimeUtf8 path;
    if (!take_text(env, database, &path)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_learn_apply(path, batch_of(handle), 0);
    give_back(env, database, path);
    return both(result);
}

JNIEXPORT void JNICALL
Java_org_limeime_core_LimeLearn_free(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    lime_learn_free(batch_of(handle));
}

/* `texts` has the table, the old two texts, and the new two texts. The app read the record just before, so each generation is right. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLearn_move(JNIEnv *env, jclass type, jbyteArray database, jobjectArray texts) {
    (void) type;
    jbyteArray array[6] = {database};
    LimeUtf8 text[6] = {{0}};
    LimeResult result = {LIME_INTERNAL, 0};
    int count = 0;
    while (count < 6) {
        if (count > 0) array[count] = (*env)->GetObjectArrayElement(env, texts, count - 1);
        if (!array[count] || !take_text(env, array[count], &text[count])) break;
        count++;
    }
    if (count == 6) result = lime_learning_move(text[0], text[1], text[2], text[3], text[4], text[5], -1);
    while (count-- > 0) give_back(env, array[count], text[count]);
    return both(result);
}

/* An input table that the user removed or installed. LimeLearn.java */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeLearn_tableCall(JNIEnv *env, jclass type, jint call, jbyteArray database, jbyteArray table) {
    (void) type;
    LimeUtf8 path = {0}, name = {0};
    LimeResult result = {LIME_INTERNAL, 0};
    if (take_text(env, database, &path) && take_text(env, table, &name)) {
        if (call == 0) result = lime_learning_forget_table(path, name);
        else if (call == 3) result = lime_data_changed(path);
        else result = lime_table_decide(path, name, call == 2);
    }
    give_back(env, table, name);
    give_back(env, database, path);
    return both(result);
}

/* ---------------------------------------------------------------- 繁簡: LimeText.java */

#define SHORT_TEXT 256

JNIEXPORT jstring JNICALL
Java_org_limeime_core_LimeText_convert(JNIEnv *env, jclass type, jint direction, jstring text) {
    (void) type;
    size_t length = (size_t) (*env)->GetStringLength(env, text), needed = 0;
    const jchar *units = (*env)->GetStringChars(env, text, NULL);
    if (!units) return NULL;
    jchar first[SHORT_TEXT], *buffer = first;
    LimeResult result = lime_han_convert_words_utf16(direction, units, length, buffer, SHORT_TEXT, &needed);
    /* After an error of the text, `needed` is 0. */
    if (result.code != LIME_OK && needed > SHORT_TEXT && (buffer = malloc(needed * sizeof *buffer))) {
        result = lime_han_convert_words_utf16(direction, units, length, buffer, needed, &needed);
    }
    (*env)->ReleaseStringChars(env, text, units);
    jstring converted = result.code == LIME_OK ? (*env)->NewString(env, buffer, (jsize) needed) : NULL;
    if (buffer != first) free(buffer);
    return converted;
}

/* ---------------------------------------------------------------- Emoji: LimeEmoji.java */

static LimeEmoji *emoji_of(jlong handle) {
    return (LimeEmoji *) (intptr_t) handle;
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeEmoji_open(JNIEnv *env, jclass type, jobject data) {
    (void) type;
    LimeEmoji *session = NULL;
    const uint8_t *start = (*env)->GetDirectBufferAddress(env, data);
    jlong size = (*env)->GetDirectBufferCapacity(env, data);
    if (start && size > 0) lime_emoji_open(start, (size_t) size, &session);
    return (jlong) (intptr_t) session;
}

/* The text has one line for each time. */
JNIEXPORT jint JNICALL
Java_org_limeime_core_LimeEmoji_setUsed(JNIEnv *env, jclass type, jlong session, jbyteArray emoji, jlongArray times) {
    (void) type;
    size_t count = (size_t) (*env)->GetArrayLength(env, times);
    if (count == 0) return lime_emoji_set_used(emoji_of(session), NULL, 0).code;
    LimeResult result = {LIME_INTERNAL, 0};
    LimeUtf8 text = {0};
    LimeEmojiUse *used = calloc(count, sizeof *used);
    jlong *seconds = used ? (*env)->GetLongArrayElements(env, times, NULL) : NULL;
    if (seconds && take_text(env, emoji, &text)) {
        const char *next = text.data, *end = text.data + text.size;
        for (size_t i = 0; i < count; i++) {
            const char *stop = next < end ? memchr(next, '\n', (size_t) (end - next)) : NULL;
            if (!stop) stop = end;
            used[i] = (LimeEmojiUse) {{next, (size_t) (stop - next)}, seconds[i]};
            next = stop < end ? stop + 1 : end;
        }
        result = lime_emoji_set_used(emoji_of(session), used, count);
    }
    give_back(env, emoji, text);
    if (seconds) (*env)->ReleaseLongArrayElements(env, times, seconds, JNI_ABORT);
    free(used);
    return result.code;
}

/* `context` has the hidden emoji, one in each line. */
static int32_t is_not_hidden(void *context, const LimeEmojiRow *row) {
    const LimeUtf8 *hidden = context;
    for (const char *next = hidden->data, *end = next + hidden->size; next < end;) {
        const char *stop = memchr(next, '\n', (size_t) (end - next));
        if (!stop) stop = end;
        if ((size_t) (stop - next) == row->emoji.size && memcmp(next, row->emoji.data, row->emoji.size) == 0) return 0;
        next = stop + 1;
    }
    return 1;
}

JNIEXPORT jint JNICALL
Java_org_limeime_core_LimeEmoji_hide(JNIEnv *env, jclass type, jlong session, jbyteArray emoji) {
    (void) type;
    LimeUtf8 hidden;
    if (!take_text(env, emoji, &hidden)) return LIME_INTERNAL;
    LimeResult result = lime_emoji_filter(emoji_of(session), is_not_hidden, &hidden);
    give_back(env, emoji, hidden);
    return result.code;
}

typedef struct {
    JNIEnv *env;
    jbyteArray lines;
} EmojiLines;

static void on_emoji(void *context, const LimeEmojiRow *rows, size_t count) {
    EmojiLines *result = context;
    size_t size = 0;
    for (size_t i = 0; i < count; i++) size += rows[i].emoji.size + 1;
    jbyte *text = malloc(size + 1), *next = text; /* malloc(0) can be null. */
    if (!text) return;
    for (size_t i = 0; i < count; i++) {
        memcpy(next, rows[i].emoji.data, rows[i].emoji.size);
        next += rows[i].emoji.size;
        *next++ = '\n';
    }
    result->lines = (*result->env)->NewByteArray(result->env, (jsize) size);
    if (result->lines) (*result->env)->SetByteArrayRegion(result->env, result->lines, 0, (jsize) size, text);
    free(text);
}

/* The kinds of LimeEmoji.java */
JNIEXPORT jbyteArray JNICALL
Java_org_limeime_core_LimeEmoji_list(JNIEnv *env, jclass type, jlong session, jint kind, jbyteArray words, jint number) {
    (void) type;
    EmojiLines result = {env, NULL};
    LimeEmoji *emoji = emoji_of(session);
    LimeUtf8 text;
    size_t limit = number > 0 ? (size_t) number : 0;
    switch (kind) {
        case LIME_EMOJI_CANDIDATE:
        case LIME_EMOJI_PANEL:
            if (!take_text(env, words, &text)) return NULL;
            lime_emoji_search(emoji, kind, text, limit, on_emoji, &result);
            give_back(env, words, text);
            break;
        case 2: lime_emoji_recent(emoji, limit, on_emoji, &result); break;
        case 3: lime_emoji_group(emoji, number, on_emoji, &result); break;
        default: break;
    }
    return result.lines;
}

/* ---------------------------------------------------------------- The scores of characters: LimeScores.java */

static LimeScores *scores_of(jlong handle) {
    return (LimeScores *) (intptr_t) handle;
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeScores_open(JNIEnv *env, jclass type, jbyteArray database, jlongArray handle) {
    (void) type;
    LimeUtf8 path;
    LimeScores *scores = NULL;
    if (!take_text(env, database, &path)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_scores_open(path, &scores);
    give_back(env, database, path);
    jlong value = (jlong) (intptr_t) scores;
    (*env)->SetLongArrayRegion(env, handle, 0, 1, &value);
    return both(result);
}

JNIEXPORT jint JNICALL
Java_org_limeime_core_LimeScores_get(JNIEnv *env, jclass type, jlong handle, jbyteArray character) {
    (void) type;
    LimeUtf8 text;
    int32_t score = 0;
    if (!take_text(env, character, &text)) return 0;
    lime_scores_get(scores_of(handle), text, &score);
    give_back(env, character, text);
    return score;
}

JNIEXPORT void JNICALL
Java_org_limeime_core_LimeScores_close(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    lime_scores_close(scores_of(handle));
}

/* ---------------------------------------------------------------- The next words: LimeNext.java */

static LimeNext *next_of(jlong handle) {
    return (LimeNext *) (intptr_t) handle;
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeNext_open(JNIEnv *env, jclass type, jbyteArray database, jlongArray handle) {
    (void) type;
    LimeUtf8 path;
    LimeNext *next = NULL;
    if (!take_text(env, database, &path)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_next_open(path, &next);
    give_back(env, database, path);
    jlong value = (jlong) (intptr_t) next;
    (*env)->SetLongArrayRegion(env, handle, 0, 1, &value);
    return both(result);
}

/* Each word: the size of the text (2 bytes), `before` (1), `kind` (1) and the text. A bit of `kind` that LIME does not know is left out. */
static void on_next(void *context, const LimeNextWord *words, size_t count) {
    Found *found = context;
    size_t size = 0;
    for (size_t i = 0; i < count; i++) {
        if (words[i].text.size > UINT16_MAX || words[i].before < 0 || words[i].before > UINT8_MAX) return;
        size += 4 + words[i].text.size;
    }
    unsigned char *list = size <= INT_MAX ? malloc(size + 1) : NULL;
    if (!list) return;
    unsigned char *next = list;
    for (size_t i = 0; i < count; i++) {
        *next++ = (unsigned char) (words[i].text.size >> 8);
        *next++ = (unsigned char) words[i].text.size;
        *next++ = (unsigned char) words[i].before;
        *next++ = (unsigned char) (words[i].kind & 15);
        if (words[i].text.size) memcpy(next, words[i].text.data, words[i].text.size);
        next += words[i].text.size;
    }
    found->list = (*found->env)->NewByteArray(found->env, (jsize) size);
    if (found->list) (*found->env)->SetByteArrayRegion(found->env, found->list, 0, (jsize) size, (const jbyte *) list);
    free(list);
}

/* lime-core reads the pairs of the user itself. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimeNext_words(JNIEnv *env, jclass type, jlong handle, jbyteArray text, jint last, jint limit, jobjectArray list) {
    (void) type;
    LimeUtf8 before;
    Found found = {.env = env};
    if (!take_text(env, text, &before)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_next_words(next_of(handle), before, last, NULL, 0, limit, on_next, &found);
    give_back(env, text, before);
    if (found.list) (*env)->SetObjectArrayElement(env, list, 0, found.list);
    return both(result);
}

JNIEXPORT void JNICALL
Java_org_limeime_core_LimeNext_close(JNIEnv *env, jclass type, jlong handle) {
    (void) env, (void) type;
    lime_next_close(next_of(handle));
}

/* ---------------------------------------------------------------- The pairs of the user: LimePairs.java */

/* Each pair: the sizes of the two texts (2 bytes each), the uses (4), the state (1) and the texts. Big-endian, as in Java. */
static void on_pairs(void *context, const LimePair *pairs, size_t count) {
    Found *found = context;
    size_t size = 0;
    for (size_t i = 0; i < count; i++) {
        if (pairs[i].first.size > UINT16_MAX || pairs[i].second.size > UINT16_MAX) return;
        size += 9 + pairs[i].first.size + pairs[i].second.size;
    }
    unsigned char *list = size <= INT_MAX ? malloc(size + 1) : NULL;
    if (!list) return;
    unsigned char *next = list;
    for (size_t i = 0; i < count; i++) {
        const LimeUtf8 *texts[2] = {&pairs[i].first, &pairs[i].second};
        uint32_t uses = (uint32_t) pairs[i].uses;
        for (int one = 0; one < 2; one++) {
            *next++ = (unsigned char) (texts[one]->size >> 8);
            *next++ = (unsigned char) texts[one]->size;
        }
        for (int shift = 24; shift >= 0; shift -= 8) *next++ = (unsigned char) (uses >> shift);
        *next++ = (unsigned char) pairs[i].state;
        for (int one = 0; one < 2; one++) {
            if (texts[one]->size) memcpy(next, texts[one]->data, texts[one]->size);
            next += texts[one]->size;
        }
    }
    found->list = (*found->env)->NewByteArray(found->env, (jsize) size);
    if (found->list) (*found->env)->SetByteArrayRegion(found->env, found->list, 0, (jsize) size, (const jbyte *) list);
    free(list);
}

/* list[0] gets the pairs. After LIME_OK it is null only if the memory was not enough. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimePairs_list(JNIEnv *env, jclass type, jbyteArray database, jobjectArray list) {
    (void) type;
    LimeUtf8 path;
    Found found = {.env = env};
    if (!take_text(env, database, &path)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_pair_list(path, on_pairs, &found);
    give_back(env, database, path);
    if (found.list) (*env)->SetObjectArrayElement(env, list, 0, found.list);
    return both(result);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimePairs_restore(JNIEnv *env, jclass type, jbyteArray database, jbyteArray supplied) {
    (void) type;
    LimeResult result = {LIME_INTERNAL, 0};
    LimeUtf8 path = {0}, from = {0};
    if (take_text(env, database, &path) && take_text(env, supplied, &from)) result = lime_pair_restore(path, from, 0, -1);
    give_back(env, supplied, from);
    give_back(env, database, path);
    return both(result);
}

/* kind: 0 removes the pair, 1 takes the removal back, and 2 adds the pair. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimePairs_change(JNIEnv *env, jclass type, jbyteArray database, jbyteArray first, jbyteArray second, jint kind) {
    (void) type;
    LimeResult result = {LIME_INTERNAL, 0};
    LimeUtf8 path = {0}, one = {0}, two = {0};
    if (take_text(env, database, &path) && take_text(env, first, &one) && take_text(env, second, &two)) {
        result = kind == 0 ? lime_pair_remove(path, one, two, 0, -1) : lime_pair_allow(path, one, two, kind == 2 ? LIME_PAIR_ADDED : 0, -1);
    }
    give_back(env, second, two);
    give_back(env, first, one);
    give_back(env, database, path);
    return both(result);
}

JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimePairs_empty(JNIEnv *env, jclass type, jbyteArray database) {
    (void) type;
    LimeUtf8 path;
    if (!take_text(env, database, &path)) return (jlong) LIME_INTERNAL << 32;
    LimeResult result = lime_pair_clear(path, 0, -1);
    give_back(env, database, path);
    return both(result);
}

/* `texts` has the key and the character of each unit. `add`: 記住新詞, else ×. */
JNIEXPORT jlong JNICALL
Java_org_limeime_core_LimePhrases_change(JNIEnv *env, jclass type, jbyteArray database, jbyteArray table, jobjectArray texts, jboolean add) {
    (void) type;
    enum { MOST = 8 };
    LimeResult result = {LIME_INTERNAL, 0};
    jsize count = (*env)->GetArrayLength(env, texts) / 2;
    if (count < 1 || count > MOST) return (jlong) LIME_ARGUMENT << 32;
    LimeUtf8 path = {0}, name = {0}, all[2 * MOST] = {{0}};
    jbyteArray parts[2 * MOST] = {0};
    int taken = take_text(env, database, &path) && take_text(env, table, &name);
    for (jsize i = 0; taken && i < 2 * count; i++) {
        parts[i] = (jbyteArray) (*env)->GetObjectArrayElement(env, texts, i);
        taken = parts[i] && take_text(env, parts[i], &all[i]);
    }
    if (taken) {
        LimeUnit units[MOST];
        for (jsize i = 0; i < count; i++) units[i] = (LimeUnit) {all[2 * i], all[2 * i + 1]};
        result = add ? lime_phrase_add(path, name, units, (size_t) count, LIME_PHRASE_COUNT_USE, -1, NULL)
                     : lime_phrase_block(path, name, units, (size_t) count, 0, -1, NULL);
    }
    for (jsize i = 2 * count - 1; i >= 0; i--) {
        if (!parts[i]) continue;
        give_back(env, parts[i], all[i]);
        (*env)->DeleteLocalRef(env, parts[i]);
    }
    give_back(env, table, name);
    give_back(env, database, path);
    return both(result);
}
