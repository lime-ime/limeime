package org.limeime.limedb;

import static org.junit.Assert.*;

import org.junit.Test;

/** Which installed tables get the notice 有新版字根. The values are from all versions of the files in Database. */
public class SharedTablesTest {
    private static final String[][] OLDER = {
            {"cj", "lime-core-cj-small-6-41ff4f3dcd-model-36a4ebf5-lime", "Cangjie3-Plus (MIT), https://github.com/Arthurmcarthur/Cangjie3-Plus; more"},
            {"cj", "lime-core-cj-big5-7-41ff4f3dcd-model-36a4ebf5-lime", null},
            {"cj", "lime-core-cj-hkscs-8-41ff4f3dcd-model-36a4ebf5-lime", null},
            {"cj", null, "cj"},
            {"cj", "", "cj"},
            {"cj", "my version", "cj"},
            {"cj", "my version", "Cangjie3-Plus (MIT), https://github.com/Arthurmcarthur/Cangjie3-Plus; more\nlines"},
            {"phonetic", "lime-core-phonetic-3-40785d152c-full-model-36a4ebf5-lime", null},
            {"phonetic", "my version", "OpenVanilla bpmf-ext.cin (public domain), https://github.com/openvanilla/openvanilla"},
            {"phonetic", null, "phonetic"},
            {"array", null, "array"},
            {"array", null, "array30-OkidoKey-regular-v2023-1.0.cin"},
            {"array", "v2026-1.0-20260329", null},
            {"array", "array30-regular-v2026-1.0", null},
            {"array", "ar30reg-v2026-1.0", null},
            {"array", "ar30reg-v2026-1.11", null},
            {"array", "my version", "廖明德 (行列輸入法), gontera (碼表), https://github.com/gontera/array30; basescore"},
    };
    private static final String[][] NO_NOTICE = {
            {"cj", "lime-core-cj-5-41ff4f3dcd-ec759057", "https://github.com/Arthurmcarthur/Cangjie3-Plus, libcangjie, Cangjie5, Unihan, CNS11643, LIME"},
            {"cj", "my version", "https://github.com/Arthurmcarthur/Cangjie3-Plus, libcangjie, Cangjie5, Unihan, CNS11643, LIME"},
            {"phonetic", "lime-core-phonetic-35b041c2a1da9ff2", "https://github.com/openvanilla/openvanilla"},
            {"array", "lime-core-array-15b9a5edd166434d", "https://github.com/gontera/array30"},
            {"cj", "1.0", "my.cin"},
            {"cj", null, null},
            {"phonetic", "", "phonetic.cin"},
            {"array", null, "myarray.lime"},
            {"cj5", null, "cj5"},
            {"scj", "lime-core-cj-small-6-41ff4f3dcd-model-36a4ebf5-lime", "cj"},
    };

    @Test
    public void eachOldTableOfLimeIsOlder() {
        for (String[] one : OLDER) assertTrue(String.join("|", one[0], one[1], one[2]), SharedTables.isOlder(one[0], one[1], one[2]));
    }

    @Test
    public void thePresentTableAndTheOnesOfTheUserAreNot() {
        for (String[] one : NO_NOTICE) assertFalse(String.join("|", one[0], one[1], one[2]), SharedTables.isOlder(one[0], one[1], one[2]));
    }
}
