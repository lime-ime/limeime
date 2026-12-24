/*
 * Copyright 2026, The LimeIME Open Source Project
 */
package org.limeime;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;

import org.junit.Test;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

import java.io.File;
import java.util.LinkedHashMap;
import java.util.Map;

import javax.xml.parsers.DocumentBuilderFactory;

/** A key sends the character that stands on it. */
public class LayoutKeyLabelsTest {

    @Test
    public void keysSendTheCharacterOnTheirLabel() throws Exception {
        File[] files = folder().listFiles((dir, name) -> name.startsWith("lime") && name.endsWith(".xml"));
        assertNotNull(files);
        int compared = 0;
        for (File file : files) {
            for (Map.Entry<Integer, String> key : keys(file).entrySet()) {
                // The strokes of 筆順 are no ASCII.
                String label = key.getValue().split("\\\\[nt]", 2)[0].replace("\\", "");
                if (key.getKey() <= 32 || label.length() != 1 || label.charAt(0) > 126) continue;
                assertEquals(file.getName(), label.toLowerCase(),
                        String.valueOf((char) key.getKey().intValue()).toLowerCase());
                compared++;
            }
        }
        assertTrue(compared > 100);
    }

    /** The page with Shift of 輕鬆 shows the roots of the normal page. */
    @Test
    public void easyInputShowsTheSameRootsWithShift() throws Exception {
        Map<Integer, String> normal = keys(new File(folder(), "lime_ez.xml"));
        Map<Integer, String> shifted = keys(new File(folder(), "lime_ez_shift.xml"));
        for (char letter = 'a'; letter <= 'z'; letter++) {
            String label = shifted.get(letter - 32);
            assertNotNull("lime_ez_shift: " + letter, label);
            assertEquals("lime_ez_shift: " + letter, normal.get((int) letter).substring(1), label.substring(1));
        }
    }

    private static File folder() {
        File folder = new File("src/main/res/xml");
        return folder.isDirectory() ? folder : new File("app/src/main/res/xml");
    }

    /** The code and the label of each key. */
    private static Map<Integer, String> keys(File file) throws Exception {
        NodeList nodes = DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(file).getElementsByTagName("Key");
        Map<Integer, String> result = new LinkedHashMap<>();
        for (int i = 0; i < nodes.getLength(); i++) {
            Element key = (Element) nodes.item(i);
            String code = key.getAttribute("limehd:codes").split(",")[0];
            if (code.matches("-?\\d+")) result.put(Integer.parseInt(code), key.getAttribute("limehd:keyLabel"));
        }
        return result;
    }
}
