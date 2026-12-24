/*
 * Copyright 2026, The LimeIME Open Source Project
 */
package org.limeime;

import static org.junit.Assert.assertEquals;

import org.junit.Test;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import javax.xml.parsers.DocumentBuilderFactory;

/** Each symbol of a phonetic keyboard has its key. */
public class PhoneticLayoutSymbolsTest {

    // The keys and the symbols on them, in the order of the tables BPMF_KEY and ETEN_KEY of LimeDB.
    private static final String STANDARD_KEYS = "1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/-";
    private static final String STANDARD_SYMBOLS = "ㄅㄆㄇㄈㄉㄊㄋㄌˇㄍㄎㄏˋㄐㄑㄒㄓㄔㄕㄖˊㄗㄘㄙ˙ㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦ";
    private static final String ETEN_KEYS = "abcdefghijklmnopqrstuvwxyz12347890-=;',./";
    private static final String ETEN_SYMBOLS = "ㄚㄅㄒㄉㄧㄈㄐㄏㄞㄖㄎㄌㄇㄋㄛㄆㄟㄜㄙㄊㄩㄍㄝㄨㄡㄠ˙ˊˇˋㄑㄢㄣㄤㄥㄦㄗㄘㄓㄔㄕ";

    @Test
    public void phoneticLayoutsHaveAKeyForEverySymbol() throws Exception {
        assertEquals(41, STANDARD_SYMBOLS.length());
        assertEquals(41, ETEN_SYMBOLS.length());
        List<String> missing = new ArrayList<>();
        addMissing(missing, "lime_phonetic", STANDARD_KEYS, STANDARD_SYMBOLS);
        addMissing(missing, "lime_et_41", ETEN_KEYS, ETEN_SYMBOLS);
        // 倚天 26 and 許氏 use the letters only and print two or three symbols on some keys.
        for (String name : new String[]{"lime_et26", "lime_hsu"}) {
            String printed = String.join("", keys(name).values());
            for (char symbol : STANDARD_SYMBOLS.toCharArray()) {
                if (printed.indexOf(symbol) < 0) missing.add(name + ": " + symbol);
            }
        }
        for (String name : new String[]{"lime_et26", "lime_hsu", "lime", "lime_number"}) {
            Map<Integer, String> keys = keys(name);
            for (char letter = 'a'; letter <= 'z'; letter++) {
                if (!keys.containsKey((int) letter)) missing.add(name + ": " + letter);
            }
        }
        assertEquals(Collections.emptyList(), missing);
    }

    private static void addMissing(List<String> missing, String name, String codes, String symbols) throws Exception {
        Map<Integer, String> keys = keys(name);
        for (int i = 0; i < codes.length(); i++) {
            String label = keys.get((int) codes.charAt(i));
            // Two layouts print ㄧ with the Chinese character 一.
            if (label == null || label.replace('一', 'ㄧ').indexOf(symbols.charAt(i)) < 0) {
                missing.add(name + ": " + codes.charAt(i) + " " + symbols.charAt(i));
            }
        }
    }

    /** The code and the label of each key. */
    private static Map<Integer, String> keys(String name) throws Exception {
        File folder = new File("src/main/res/xml");
        if (!folder.isDirectory()) folder = new File("app/src/main/res/xml");
        NodeList nodes = DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(new File(folder, name + ".xml")).getElementsByTagName("Key");
        Map<Integer, String> result = new LinkedHashMap<>();
        for (int i = 0; i < nodes.getLength(); i++) {
            Element key = (Element) nodes.item(i);
            String code = key.getAttribute("limehd:codes").split(",")[0];
            if (code.matches("-?\\d+")) result.put(Integer.parseInt(code), key.getAttribute("limehd:keyLabel"));
        }
        return result;
    }
}
