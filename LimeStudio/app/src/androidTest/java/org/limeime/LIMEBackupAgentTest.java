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

package org.limeime;

import static org.junit.Assert.assertEquals;

import android.content.pm.ApplicationInfo;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;

/** The automatic backup of Android has only the settings. What the user typed never goes to the Google account. */
@RunWith(AndroidJUnit4.class)
public class LIMEBackupAgentTest {
    /** With this flag, or without the agent, Android would save all files of LIME, also lime.db. */
    @Test
    public void androidSavesNoFiles() {
        ApplicationInfo info = InstrumentationRegistry.getInstrumentation().getTargetContext().getApplicationInfo();
        assertEquals(LIMEBackupAgent.class.getName(), info.backupAgentName);
        assertEquals(0, info.flags & ApplicationInfo.FLAG_FULL_BACKUP_ONLY);
    }
}
