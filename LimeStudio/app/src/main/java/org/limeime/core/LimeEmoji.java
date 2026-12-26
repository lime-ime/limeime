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

package org.limeime.core;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.graphics.Paint;
import android.util.Log;

import androidx.annotation.Nullable;

import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.function.Predicate;

/**
 * The emoji of lime-core. The rules are in native/lime-core/include/lime_emoji.h. LimeEmoji.swift is the same for iOS.
 * <p>
 * One session for the whole process. It is never closed, so all threads can call all functions at the same time. After an error, a list is
 * empty. The counts of the user stay in the table emoji_user: {@link org.limeime.limedb.LimeDB} gives them with {@link #setUsed}.
 */
public final class LimeEmoji {
    private static final String TAG = "LimeEmoji";
    /** build.gradle copies it from lime-core. */
    private static final String FILE = "emoji.bin";
    /** The time of a search grows with its text, and a user can paste a long one. */
    private static final int LONGEST_TEXT = 100;
    /** The numbers of lime_core_jni.c. */
    private static final int CANDIDATES = 0, PANEL = 1, RECENT = 2, GROUP = 3;
    /** Smileys, people, animals, food, travel, activities, objects, symbols, flags */
    public static final int GROUPS = 9;

    static {
        System.loadLibrary("limecore");
    }

    /** Every phone can show it. If the question below says no, then the question is wrong and not the phone. */
    private static final String KNOWN_TO_ALL = "😀";

    private static boolean opened;
    @Nullable
    private static LimeEmoji shared;

    /** lime-core reads these bytes until the end of the process. */
    @SuppressWarnings({"FieldCanBeLocal", "unused"})
    private final ByteBuffer data;
    private final long session;

    private LimeEmoji(ByteBuffer data, long session) {
        this.data = data;
        this.session = session;
    }

    /**
     * The first call reads the whole file and asks the phone about each emoji. {@code SearchServer} makes it in a background thread when the
     * keyboard starts, and all others wait for its end. So no list ever has an emoji that the phone cannot show. Not possible is null, and
     * a later call does not try again.
     */
    @Nullable
    public static synchronized LimeEmoji get(Context context) {
        if (opened) return shared;
        opened = true;
        try (AssetFileDescriptor file = context.getAssets().openFd(FILE); FileInputStream stream = file.createInputStream()) {
            ByteBuffer data = stream.getChannel().map(FileChannel.MapMode.READ_ONLY, file.getStartOffset(), file.getLength());
            long session = open(data);
            if (session != 0) {
                LimeEmoji emoji = new LimeEmoji(data, session);
                emoji.showOnly(LimeEmoji::canShow);
                shared = emoji;
            } else {
                Log.e(TAG, "lime-core refuses " + FILE);
            }
        } catch (IOException e) {
            Log.e(TAG, "Cannot read " + FILE, e);
        }
        return shared;
    }

    /** @return true if the phone has one picture for it, and not an empty box or several pictures beside each other */
    public static boolean canShow(String emoji) {
        Paint paint = new Paint();
        // Some fonts have the emoji only without the sign for a colored picture.
        return paint.hasGlyph(emoji) || emoji.indexOf('\uFE0F') >= 0 && paint.hasGlyph(emoji.replace("\uFE0F", ""));
    }

    /** All lists leave out the others. A new call replaces the answers of the last one. */
    public void showOnly(Predicate<String> canShow) {
        hide(Collections.emptyList());
        if (!canShow.test(KNOWN_TO_ALL)) {
            Log.w(TAG, "The phone gives no answer about its emoji, so LIME shows all");
            return;
        }
        List<String> hidden = new ArrayList<>();
        for (int group = 0; group < GROUPS; group++) {
            for (String emoji : group(group)) if (!canShow.test(emoji)) hidden.add(emoji);
        }
        hide(hidden);
    }

    private void hide(List<String> emoji) {
        if (hide(session, String.join("\n", emoji).getBytes(StandardCharsets.UTF_8)) != LimeCore.OK) Log.e(TAG, "lime-core hides no emoji");
    }

    /** For the candidates of a word or of the typed letters */
    public List<String> candidates(String text, int limit) {
        return list(CANDIDATES, text, limit);
    }

    /** For the search field of the panel */
    public List<String> panel(String text, int limit) {
        return list(PANEL, text, limit);
    }

    /** The emoji of {@link #setUsed}, the last use first */
    public List<String> recent(int limit) {
        return list(RECENT, "", limit);
    }

    /** All emoji of one of the {@link #GROUPS} */
    public List<String> group(int group) {
        return list(GROUP, "", group);
    }

    /** The recent emoji change the order of the other lists too. The new ones replace the old ones. */
    public void setUsed(List<String> emoji, long[] lastUsed) {
        if (setUsed(session, String.join("\n", emoji).getBytes(StandardCharsets.UTF_8), lastUsed) != LimeCore.OK) {
            Log.e(TAG, "lime-core refuses the recent emoji");
        }
    }

    private List<String> list(int kind, String text, int number) {
        if (text.length() > LONGEST_TEXT) {
            text = text.substring(0, Character.isHighSurrogate(text.charAt(LONGEST_TEXT - 1)) ? LONGEST_TEXT - 1 : LONGEST_TEXT);
        }
        byte[] found = list(session, kind, text.getBytes(StandardCharsets.UTF_8), number);
        if (found == null) Log.e(TAG, "No list of the kind " + kind);
        if (found == null || found.length == 0) return Collections.emptyList();
        return Arrays.asList(new String(found, StandardCharsets.UTF_8).split("\n"));
    }

    /** @return 0 after an error */
    private static native long open(ByteBuffer data);

    /** @param emoji one in each line */
    private static native int hide(long session, byte[] emoji);

    /** @param emoji one line for each time */
    private static native int setUsed(long session, byte[] emoji, long[] lastUsed);

    /**
     * @param number the limit, or the number of the group
     * @return one emoji in each line, or null after an error
     */
    @Nullable
    private static native byte[] list(long session, int kind, byte[] text, int number);
}
