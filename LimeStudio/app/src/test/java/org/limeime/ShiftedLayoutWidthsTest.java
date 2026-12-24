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
import java.util.ArrayList;
import java.util.List;

import javax.xml.parsers.DocumentBuilderFactory;

/** The keys must not move under the finger when Shift is pressed. */
public class ShiftedLayoutWidthsTest {

    @Test
    public void shiftedLayoutsKeepTheKeyWidths() throws Exception {
        File folder = new File("src/main/res/xml");
        if (!folder.isDirectory()) folder = new File("app/src/main/res/xml");
        File[] shifted = folder.listFiles((dir, name) -> name.startsWith("lime") && name.endsWith("_shift.xml"));
        assertNotNull(folder.getAbsolutePath(), shifted);
        List<String> compared = new ArrayList<>();
        for (File file : shifted) {
            String name = file.getName().replace("_shift.xml", "");
            File normal = new File(folder, name + ".xml");
            // The shifted page of the stroke keyboard is another keyboard, with four rows.
            if (!normal.exists() || name.equals("lime_wb")) continue;
            assertEquals(name, widths(normal), widths(file));
            compared.add(name);
        }
        assertTrue(compared.toString(), compared.contains("lime_et_41"));
    }

    /** The width of each key in each row, with the default of the row or of the keyboard. */
    private static List<List<String>> widths(File file) throws Exception {
        Element keyboard = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file).getDocumentElement();
        List<List<String>> result = new ArrayList<>();
        NodeList rows = keyboard.getElementsByTagName("Row");
        for (int i = 0; i < rows.getLength(); i++) {
            Element row = (Element) rows.item(i);
            String rowWidth = width(row, width(keyboard, ""));
            List<String> keys = new ArrayList<>();
            NodeList nodes = row.getElementsByTagName("Key");
            for (int j = 0; j < nodes.getLength(); j++) keys.add(width((Element) nodes.item(j), rowWidth));
            result.add(keys);
        }
        return result;
    }

    private static String width(Element element, String fallback) {
        String value = element.getAttribute("limehd:keyWidth");
        return value.isEmpty() ? fallback : value;
    }
}
