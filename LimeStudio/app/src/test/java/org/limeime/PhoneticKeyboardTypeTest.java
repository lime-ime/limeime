/*
 * Copyright 2026, The LimeIME Open Source Project
 */
package org.limeime;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import org.junit.Test;
import org.limeime.data.PhoneticKeyboardType;

public class PhoneticKeyboardTypeTest {

    private static final String[] TYPES = {"standard", "phonetic", "eten", "eten26", "eten26_symbol", "hsu", "hsu_symbol"};

    @Test
    public void aLayoutWithSymbolsSetsItsOwnType() {
        for (String type : TYPES) {
            assertEquals("standard", PhoneticKeyboardType.withLayout(type, "phonetic"));
            assertEquals("eten", PhoneticKeyboardType.withLayout(type, "phoneticet41"));
            assertEquals("eten26_symbol", PhoneticKeyboardType.withLayout(type, "et26"));
            assertEquals("hsu_symbol", PhoneticKeyboardType.withLayout(type, "hsu"));
        }
    }

    @Test
    public void aGeneralLayoutKeepsTheReadingOfTheKeys() {
        for (String layout : new String[]{"lime", "limenum", "limenumsym", "cj", "phonenum"}) {
            for (String type : new String[]{"standard", "phonetic", "eten", "eten26", "hsu"}) {
                assertEquals(type, PhoneticKeyboardType.withLayout(type, layout));
            }
            assertEquals("eten26", PhoneticKeyboardType.withLayout("eten26_symbol", layout));
            assertEquals("hsu", PhoneticKeyboardType.withLayout("hsu_symbol", layout));
        }
    }

    @Test
    public void aStoredPairIsRepairedOnlyWithoutADoubt() {
        assertEquals("hsu_symbol", PhoneticKeyboardType.repaired("standard", "hsu"));
        assertEquals("hsu_symbol", PhoneticKeyboardType.repaired("eten", "hsu"));
        assertEquals("eten26_symbol", PhoneticKeyboardType.repaired("phonetic", "et26"));
        assertEquals("eten", PhoneticKeyboardType.repaired("hsu", "phoneticet41"));
        // The names of the types in a backup of an iPhone.
        assertEquals("eten", PhoneticKeyboardType.repaired("et_41", "phoneticet41"));
        // LIME already reads the keys as they are shown.
        assertEquals("hsu", PhoneticKeyboardType.repaired("hsu", "hsu"));
        assertEquals("eten26", PhoneticKeyboardType.repaired("eten26", "et26"));
        assertEquals("eten", PhoneticKeyboardType.repaired("eten", "phoneticet41"));
        // A download of the table sets the layout of 標準 for every type. General layouts go with every type.
        for (String type : TYPES) {
            for (String layout : new String[]{"phonetic", "lime", "limenum", "", null}) {
                assertEquals(type, PhoneticKeyboardType.repaired(type, layout));
            }
        }
        assertNull(PhoneticKeyboardType.repaired(null, "phonetic"));
    }
}
