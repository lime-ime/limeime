package org.limeime.ui.view;

import static org.junit.Assert.*;

import androidx.test.ext.junit.runners.AndroidJUnit4;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** The download list: one table each for 注音, 倉頡 and 行列, and the other input methods as before. */
@RunWith(AndroidJUnit4.class)
public class TableListTest {
    @Test
    public void eachInputMethodHasItsFiles() {
        List<String> list = new ArrayList<>();
        for (ImInstallFragment.ImFamily family : ImInstallFragment.buildFamilyList()) {
            StringBuilder text = new StringBuilder(family.tableName);
            for (ImInstallFragment.CloudVariant variant : family.cloudVariants) text.append(' ').append(variant.url.replaceFirst(".*/Database/", ""));
            list.add(text.toString());
        }
        assertEquals(Arrays.asList("phonetic lime7/phonetic.limedb", "cj lime7/cj.limedb", "cj4 hahacj.limedb", "cj5 cj5.limedb", "scj scj.limedb",
                "ecj ecj.zip ecjhk.zip", "dayi dayi.zip dayiuni.zip dayiunip.zip", "tricode tricode.limedb", "ez ez.limedb", "array lime7/array.limedb",
                "array10 array10.limedb", "wb wb.zip", "hs hs.zip hs1.zip hs2.zip hs3.zip", "pinyin pinyin.zip pinyingb.zip", "custom", "related"), list);
        assertTrue(ImInstallFragment.urlOf("cj").endsWith("/lime7/cj.limedb"));
        assertNull(ImInstallFragment.urlOf("custom"));
    }
}
