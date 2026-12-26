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

package org.limeime.ui.controller;

import android.content.Context;
import android.util.Log;

import org.limeime.DBServer;

import java.io.IOException;

/**
 * Starts the first start of LIME 7 in the background. It is a {@link DataTask}, so that no import and no restore changes the
 * database at the same time. The user can type, and sees it only if one of these has to wait.
 */
public final class FirstStartTask {
    private static final String TAG = "FirstStartTask";

    private FirstStartTask() {
    }

    /**
     * The app and the keyboard call it when they start, and each {@link DataTask} when it ends. It does nothing if there is
     * nothing to do. If it fails, or if another task runs, one of these calls comes again.
     */
    public static void start(Context context) {
        if (!DBServer.isFirstStartEnabled()) return;
        Context app = context.getApplicationContext();
        Thread thread = new Thread(() -> {
            DBServer server = DBServer.getInstance(app);
            try {
                server.prepareModel();
            } catch (IOException | RuntimeException e) {
                Log.e(TAG, "The present search stays in use", e);
            }
            if (server.isFirstStartPaused() || !server.needsFirstStart()) return;
            DataTask task = DataTask.beginQuietly();
            if (task == null) return;
            try {
                if (!server.runFirstStart()) Log.i(TAG, "The user is typing. The next start does it.");
            } catch (IOException | RuntimeException e) {
                Log.e(TAG, "The old database stays in use", e);
            } finally {
                task.end();
            }
        }, TAG);
        thread.setPriority(Thread.MIN_PRIORITY);
        thread.start();
    }
}
